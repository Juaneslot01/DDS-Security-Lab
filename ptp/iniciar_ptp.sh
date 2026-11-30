#!/usr/bin/env bash
# ==============================================================================
#  ptp/iniciar_ptp.sh — Arranca ptp4l en segundo plano y guarda su registro
#
#  Uso (como root):
#    PC (maestro):        sudo ./ptp/iniciar_ptp.sh master <interfaz>
#    Raspberry (esclavo): sudo ./ptp/iniciar_ptp.sh slave  <interfaz>
#
#  Cada línea del registro lleva al inicio la hora del sistema en segundos
#  epoch (con microsegundos), para poder cruzarla con las corridas.
#  Registro: ptp/logs/ptp4l_<rol>_<host>_<fecha>.log
#  Enlace al registro activo: ptp/logs/ptp4l_<rol>_actual.log
# ==============================================================================
set -euo pipefail
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- Modo interno: ejecuta ptp4l y añade la marca de tiempo a cada línea ---
if [[ "${1:-}" == "__run" ]]; then
    ROL="$2"; IFACE="$3"; LOG="$4"
    CORE_PREFIX=""
    if [[ "$ROL" == "slave" ]] && command -v taskset >/dev/null; then
        CORE_PREFIX="taskset -c 2"   # aleja ptp4l del núcleo de los contenedores
    fi
    $CORE_PREFIX stdbuf -oL -eL ptp4l -i "$IFACE" -f "${DIR}/ptp_${ROL}.cfg" -m 2>&1 |
    while IFS= read -r linea; do
        printf '%s %s\n' "$EPOCHREALTIME" "$linea"
    done >> "$LOG"
    exit 0
fi

# --- Modo normal ---
ROL="${1:-}"; IFACE="${2:-}"
if [[ "$ROL" != "master" && "$ROL" != "slave" ]] || [[ -z "$IFACE" ]]; then
    echo "Uso: sudo $0 master|slave <interfaz>" >&2
    exit 1
fi
[[ $EUID -eq 0 ]] || { echo "Ejecuta con sudo." >&2; exit 1; }
command -v ptp4l >/dev/null || { echo "Falta linuxptp: sudo apt install -y linuxptp" >&2; exit 1; }
ip link show "$IFACE" >/dev/null 2>&1 || { echo "La interfaz '$IFACE' no existe (ver: ip -br link)" >&2; exit 1; }

# Un solo ptp4l a la vez
if pgrep -x ptp4l >/dev/null; then
    echo "Deteniendo ptp4l anterior..."
    pkill -x ptp4l || true
    sleep 1
fi

LOGDIR="${DIR}/logs"
mkdir -p "$LOGDIR"
LOG="${LOGDIR}/ptp4l_${ROL}_$(hostname)_$(date +%Y%m%d_%H%M%S).log"
touch "$LOG"
chmod 644 "$LOG"
ln -sfn "$(basename "$LOG")" "${LOGDIR}/ptp4l_${ROL}_actual.log"

# Capacidades de timestamping de la interfaz (queda como evidencia en el registro)
{
    echo "# rol=${ROL} interfaz=${IFACE} host=$(hostname) inicio=$(date -Is)"
    echo "# kernel=$(uname -r) linuxptp=$(ptp4l -v 2>&1 | head -n1)"
    if command -v ethtool >/dev/null; then ethtool -T "$IFACE" 2>&1 | sed 's/^/# /'; fi
} >> "$LOG"

setsid "$0" __run "$ROL" "$IFACE" "$LOG" < /dev/null > /dev/null 2>&1 &

sleep 2
if pgrep -x ptp4l >/dev/null; then
    echo "ptp4l (${ROL}) en ejecución sobre ${IFACE}."
    echo "Registro: ${LOG}"
    echo "Revisa el estado con: ./ptp/estado_ptp.sh"
else
    echo "ptp4l no arrancó. Últimas líneas del registro:" >&2
    tail -n 20 "$LOG" >&2
    exit 1
fi
