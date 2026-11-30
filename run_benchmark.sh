#!/usr/bin/env bash
# ==============================================================================
#  run_benchmark.sh — Orquestador de la campaña experimental (se ejecuta en el PC)
#
#  Uso (desde la raíz del repo, en el PC):
#    ./run_benchmark.sh              # toda la campaña definida en lab.conf
#    ./run_benchmark.sh --prueba     # 1 corrida corta por escenario (verificación)
#
#  - Topología: publicador en la Raspberry Pi, suscriptor en el PC.
#  - Ejecuta CORRIDAS repeticiones de cada combinación escenario x payload,
#    en orden aleatorio (semilla fija) o secuencial según lab.conf.
#  - Si se interrumpe, al volver a lanzarlo continúa con las corridas pendientes.
#  - Resultados en resultados/<CAMPANA>/:
#      latencia/Latencia_<esc>_<payload>B_run<rep>.csv   (PC)
#      recursos/Recursos_<esc>_<payload>B_run<rep>.csv   (copiados de la Pi)
#      ptp/        registros de ptp4l de ambos equipos
#      metadata/   corridas.csv, plan.csv, versiones, configuración, commit
# ==============================================================================
set -uo pipefail
# Locale C: con un idioma en español, $EPOCHREALTIME usaría coma decimal y rompería los CSV
export LC_ALL=C

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$RAIZ"
source ./lab.conf

MODO="completo"
if [[ "${1:-}" == "--prueba" ]]; then
    MODO="prueba"
    CAMPANA="${CAMPANA}_prueba"
    CORRIDAS=1
    MENSAJES=2000
    PAYLOADS="1024"
    ENFRIAMIENTO_S=3
fi

OUT="${RAIZ}/resultados/${CAMPANA}"
mkdir -p "${OUT}/latencia" "${OUT}/recursos" "${OUT}/ptp" "${OUT}/metadata"
REG="${OUT}/metadata/corridas.csv"
PLAN="${OUT}/metadata/plan.csv"

# Conexión SSH reutilizable (evita renegociar en cada comando)
SSH_OPTS=(-o ControlMaster=auto -o ControlPath="/tmp/ssh-dds-%r@%h:%p" -o ControlPersist=15m
          -o ServerAliveInterval=30 -o BatchMode=yes)
# -n: ssh no debe leer la entrada estándar (si no, consume el plan de corridas)
pi() { ssh -n "${SSH_OPTS[@]}" "${PI_USER}@${PI_IP}" "$@"; }

MOUNT_PC=(-v "${RAIZ}/security:/app/security:ro" -e "DDS_INTERFACE_IP=${PC_IP}")
MOUNT_PI="-v ${DIR_PI}/security:/app/security:ro -e DDS_INTERFACE_IP=${PI_IP}"

log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
fail() { printf '\n[ERROR] %s\n' "$*" >&2; exit 1; }

limpiar() {
    docker rm -f dds_subscriber >/dev/null 2>&1 || true
    pi "docker rm -f pi_publisher >/dev/null 2>&1; pkill -f [m]onitor_recursos.py >/dev/null 2>&1" || true
}
trap 'echo; log "Interrumpido. Limpiando contenedores..."; limpiar; exit 130' INT TERM

# ------------------------------------------------------------------------------
# 1. Verificaciones previas
# ------------------------------------------------------------------------------
log "Verificaciones previas..."
pi true || fail "No hay conexión SSH sin contraseña con ${PI_USER}@${PI_IP} (ver docs/GUIA_EJECUCION.md)."
docker image inspect "$IMAGEN" >/dev/null 2>&1 || fail "Falta la imagen '${IMAGEN}' en el PC (docker build -t ${IMAGEN} .)."
pi "docker image inspect ${IMAGEN} >/dev/null 2>&1" || fail "Falta la imagen '${IMAGEN}' en la Pi."
[[ -f security/pki/maincacert.pem ]] || fail "Faltan los artefactos de seguridad (bash generate_security_artifacts.sh)."
CA_PC=$(sha256sum security/pki/maincacert.pem | cut -d' ' -f1)
CA_PI=$(pi "sha256sum ${DIR_PI}/security/pki/maincacert.pem 2>/dev/null" | cut -d' ' -f1)
[[ "$CA_PC" == "$CA_PI" ]] || fail "La CA de la Pi no coincide con la del PC (./scripts/sincronizar_seguridad.sh)."
pi "test -f ${DIR_PI}/monitor_recursos.py" || fail "No está monitor_recursos.py en ${DIR_PI} (¿git pull en la Pi?)."

if pi "pgrep -x ptp4l >/dev/null"; then
    log "PTP en la Pi: $(pi "cd ${DIR_PI} && ./ptp/estado_ptp.sh 30 | tail -n 1")"
else
    [[ "$MODO" == "prueba" ]] || fail "ptp4l no está corriendo en la Pi (sudo ./ptp/iniciar_ptp.sh slave ${PI_IFACE})."
    log "AVISO: ptp4l no está corriendo en la Pi (se permite solo en --prueba)."
fi
pgrep -x ptp4l >/dev/null || log "AVISO: ptp4l no está corriendo en el PC (maestro)."

# El Wi-Fi debe estar apagado durante la campaña (ruido de red y de CPU)
if pi "ip -br link show wlan0 2>/dev/null | grep -qw UP"; then
    [[ "$MODO" == "prueba" ]] || fail "El Wi-Fi de la Pi está encendido (sudo ip link set wlan0 down)."
    log "AVISO: el Wi-Fi de la Pi está encendido (se permite solo en --prueba)."
fi
for w in /sys/class/net/*/wireless; do
    [[ -e "$w" ]] || continue
    WIF=$(basename "$(dirname "$w")")
    if ip -br link show "$WIF" 2>/dev/null | grep -qw UP; then
        log "AVISO: el Wi-Fi del PC (${WIF}) está encendido; apágalo durante la campaña (sudo ip link set ${WIF} down)."
    fi
done

# ------------------------------------------------------------------------------
# 2. Metadatos de la campaña (solo la primera vez)
# ------------------------------------------------------------------------------
if [[ ! -f "${OUT}/metadata/versiones.txt" ]]; then
    log "Guardando metadatos de la campaña..."
    cp lab.conf "${OUT}/metadata/lab.conf"
    {
        echo "campana=${CAMPANA}"
        echo "inicio=$(date -Is)"
        echo "commit=$(git rev-parse HEAD 2>/dev/null) $(git diff --quiet 2>/dev/null || echo '(con cambios sin commit)')"
        echo
        echo "### PC"
        uname -a
        grep -m1 "model name" /proc/cpuinfo || true
        grep MemTotal /proc/meminfo
        docker --version
        command -v ptp4l >/dev/null && ptp4l -v 2>&1 | head -n1 | sed 's/^/linuxptp /'
        echo "Imagen (PC):"
        docker run --rm "$IMAGEN" dpkg-query -W -f='${Package} ${Version}\n' ros-humble-fastrtps ros-humble-fastcdr libssl-dev
        docker run --rm "$IMAGEN" openssl version
        echo
        echo "### Raspberry Pi"
        pi "uname -a; tr -d '\\0' < /proc/device-tree/model; echo; grep MemTotal /proc/meminfo; docker --version; ptp4l -v 2>&1 | head -n1 | sed 's/^/linuxptp /'; grep -m1 Features /proc/cpuinfo"
        echo "Imagen (Pi):"
        pi "docker run --rm ${IMAGEN} dpkg-query -W -f='\${Package} \${Version}\n' ros-humble-fastrtps ros-humble-fastcdr libssl-dev; docker run --rm ${IMAGEN} openssl version"
        echo
        echo "### Ajustes de medición (PC, ${PC_IFACE})"
        cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null | sed 's/^/governor /'
        command -v cpupower >/dev/null && cpupower idle-info 2>/dev/null | grep -E "^(POLL|C[0-9]+)"
        ethtool -c "$PC_IFACE" 2>/dev/null | grep -E "^(rx-usecs|rx-frames|tx-frames):"
        ethtool --show-eee "$PC_IFACE" 2>/dev/null | grep -i "EEE status"
        echo "### Ajustes de medición (Pi, ${PI_IFACE})"
        pi "cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor | sed 's/^/governor /'; ethtool -c ${PI_IFACE} 2>/dev/null | grep -E '^(rx-usecs|rx-frames|tx-frames):'; ethtool --show-eee ${PI_IFACE} 2>/dev/null | grep -i 'EEE status'"
        echo "### PTP (esclavo, últimos 60 s antes de empezar)"
        pi "cd ${DIR_PI} && ./ptp/estado_ptp.sh 60 | tail -n 1"
        echo
    } > "${OUT}/metadata/versiones.txt" 2>&1
fi

[[ -f "$REG" ]] || echo "orden,escenario,payload,rep,inicio_epoch,fin_epoch,recibidas,esperadas,estado,pi_carga_1m,pi_temp_inicio_c,ptp_ultima_linea" > "$REG"

# ------------------------------------------------------------------------------
# 3. Plan de ejecución (se genera una vez y se reutiliza al reanudar)
# ------------------------------------------------------------------------------
if [[ ! -f "$PLAN" ]]; then
    {
        for esc in $ESCENARIOS; do
            for pl in $PAYLOADS; do
                for ((r = 1; r <= CORRIDAS; r++)); do
                    echo "${esc},${pl},${r}"
                done
            done
        done
    } > "${PLAN}.tmp"
    if [[ "$ORDEN" == "aleatorio" ]]; then
        shuf --random-source=<(openssl enc -aes-256-ctr -pass pass:"$SEMILLA" -nosalt </dev/zero 2>/dev/null) \
            "${PLAN}.tmp" > "$PLAN"
    else
        cp "${PLAN}.tmp" "$PLAN"
    fi
    rm -f "${PLAN}.tmp"
fi
TOTAL=$(wc -l < "$PLAN")
log "Plan: ${TOTAL} corridas (orden ${ORDEN}). Resultados en ${OUT}"

pi "mkdir -p ${DIR_PI}/resultados_tmp"

# ------------------------------------------------------------------------------
# 4. Calentamiento (descartado)
# ------------------------------------------------------------------------------
log "Calentamiento inicial (no se guarda)..."
limpiar
docker run --rm -d --name dds_subscriber --cpuset-cpus="$CPU_CORE" --net=host --ipc=host \
    "${MOUNT_PC[@]}" -w /app "$IMAGEN" ./build/payload subscriber encrypt 3000 5 >/dev/null
sleep 2
pi "timeout 120 docker run --rm --name pi_publisher --cpuset-cpus='${CPU_CORE}' --net=host --ipc=host ${MOUNT_PI} -w /app ${IMAGEN} ./build/payload publisher 3000 1024 ${SLEEP_US} encrypt" >/dev/null 2>&1
limpiar
sleep "$ENFRIAMIENTO_S"

# ------------------------------------------------------------------------------
# 5. Corridas
# ------------------------------------------------------------------------------
N=0
# El plan se lee por el descriptor 3 para que ningún comando del bucle lo consuma
while IFS=, read -r ESC PL REP <&3; do
    N=$((N + 1))
    NOMBRE="${ESC}_${PL}B_run${REP}"
    CSV_LAT="${OUT}/latencia/Latencia_${NOMBRE}.csv"
    CSV_REC="${OUT}/recursos/Recursos_${NOMBRE}.csv"
    REC_PI="${DIR_PI}/resultados_tmp/Recursos_${NOMBRE}.csv"

    # Reanudación: saltar corridas ya completadas
    if grep -q "^[0-9]*,${ESC},${PL},${REP},.*,ok," "$REG" 2>/dev/null; then
        continue
    fi

    log "[${N}/${TOTAL}] escenario=${ESC} payload=${PL}B rep=${REP}"
    limpiar

    # Estado de la Pi antes de la corrida
    ESTADO_PI=$(pi "cut -d' ' -f1 /proc/loadavg; echo \$(( \$(cat /sys/class/thermal/thermal_zone0/temp) / 1000 ))")
    CARGA=$(echo "$ESTADO_PI" | sed -n 1p)
    TEMP=$(echo "$ESTADO_PI" | sed -n 2p)
    PTP_LINEA=$(pi "grep -v '^#' ${DIR_PI}/ptp/logs/ptp4l_slave_actual.log 2>/dev/null | tail -n1" | tr ',' ';' | tr -d '\r')

    # a) Monitor de recursos en la Pi (núcleo separado)
    # Solo el monitor va a segundo plano (no la lista "cd && ..."), en su propia sesión,
    # para que el ssh vuelva de inmediato y no quede esperando a que el monitor termine
    pi "cd ${DIR_PI} && (setsid nohup taskset -c ${MONITOR_CORE} python3 monitor_recursos.py pi_publisher ${REC_PI} ${MONITOR_INTERVALO} ${CPU_CORE} </dev/null >/dev/null 2>&1 &)"

    # b) Suscriptor en el PC
    docker run --rm --name dds_subscriber --cpuset-cpus="$CPU_CORE" --net=host --ipc=host \
        "${MOUNT_PC[@]}" -w /app "$IMAGEN" \
        ./build/payload subscriber "$ESC" "$MENSAJES" "$TIMEOUT_SUB_S" < /dev/null > "$CSV_LAT" 2>"${CSV_LAT%.csv}.err" &
    SUB_PID=$!
    sleep 2

    # c) Publicador en la Pi
    INICIO=$EPOCHREALTIME
    pi "timeout ${TIMEOUT_CORRIDA_S} docker run --rm --name pi_publisher --cpuset-cpus='${CPU_CORE}' --net=host --ipc=host ${MOUNT_PI} -w /app ${IMAGEN} ./build/payload publisher ${MENSAJES} ${PL} ${SLEEP_US} ${ESC}" \
        > /dev/null 2>"${CSV_LAT%.csv}.pub.err"
    RC_PUB=$?

    # d) Esperar a que el suscriptor termine solo (recibe todo o se agota su timeout)
    ESPERA=0
    while kill -0 "$SUB_PID" 2>/dev/null && (( ESPERA < TIMEOUT_SUB_S + 20 )); do
        sleep 1; ESPERA=$((ESPERA + 1))
    done
    if kill -0 "$SUB_PID" 2>/dev/null; then
        log "   Suscriptor sin terminar; se fuerza el cierre."
        docker rm -f dds_subscriber >/dev/null 2>&1
    fi
    wait "$SUB_PID" 2>/dev/null
    FIN=$EPOCHREALTIME

    # e) Detener monitor y traer su CSV
    pi "pkill -f '[m]onitor_recursos.py pi_publisher' >/dev/null 2>&1" || true
    sleep 1
    scp -q "${SSH_OPTS[@]}" "${PI_USER}@${PI_IP}:${REC_PI}" "$CSV_REC" 2>/dev/null || log "   AVISO: no se pudo copiar el CSV de recursos."

    # f) Registro de la corrida
    RECIBIDAS=$(( $(wc -l < "$CSV_LAT") - 1 ))
    (( RECIBIDAS < 0 )) && RECIBIDAS=0
    if (( RC_PUB != 0 )); then
        ESTADO="error_publicador_${RC_PUB}"
    elif (( RECIBIDAS == 0 )); then
        ESTADO="sin_datos"
    else
        ESTADO="ok"
    fi
    echo "${N},${ESC},${PL},${REP},${INICIO},${FIN},${RECIBIDAS},${MENSAJES},${ESTADO},${CARGA},${TEMP},${PTP_LINEA}" >> "$REG"
    log "   recibidas=${RECIBIDAS}/${MENSAJES} estado=${ESTADO} temp_inicio=${TEMP}°C"

    # g) Enfriamiento
    sleep "$ENFRIAMIENTO_S"
done 3< "$PLAN"

# ------------------------------------------------------------------------------
# 6. Cierre: registros PTP y respaldo
# ------------------------------------------------------------------------------
log "Copiando registros PTP..."
scp -q "${SSH_OPTS[@]}" "${PI_USER}@${PI_IP}:${DIR_PI}/ptp/logs/*.log" "${OUT}/ptp/" 2>/dev/null || log "AVISO: no se copiaron los registros PTP de la Pi."
cp ptp/logs/*.log "${OUT}/ptp/" 2>/dev/null || true

FALTAN=$(grep -vc ",ok," <(tail -n +2 "$REG") || true)
COMPLETAS=$(grep -c ",ok," "$REG" || true)
echo "fin=$(date -Is)" >> "${OUT}/metadata/versiones.txt"

TAR="${RAIZ}/resultados/${CAMPANA}_$(date +%Y%m%d_%H%M).tar.gz"
tar czf "$TAR" -C "${RAIZ}/resultados" "$CAMPANA"
log "Corridas completas: ${COMPLETAS}/${TOTAL}. Registros no válidos: ${FALTAN}."
log "Respaldo: ${TAR}"
log "Súbelo a la nube (Drive/OneDrive) antes de hacer cualquier otra cosa."
