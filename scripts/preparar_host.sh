#!/usr/bin/env bash
# ==============================================================================
#  scripts/preparar_host.sh — Deja el equipo en condiciones de medición
#
#  Uso (en el PC y en la Pi, antes de cada sesión de medición):
#    PC:  sudo ./scripts/preparar_host.sh enp42s0     (interfaz del cable directo)
#    Pi:  sudo ./scripts/preparar_host.sh eth0
#
#  Los cambios NO son permanentes: después de reiniciar hay que volver a
#  ejecutar el script (y volver a arrancar ptp4l).
# ==============================================================================
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecuta con sudo." >&2; exit 1; }

IFACE="${1:-}"
if [[ -z "$IFACE" ]] || ! ip link show "$IFACE" >/dev/null 2>&1; then
    echo "Uso: sudo $0 <interfaz del cable directo>   (PC: enp42s0, Pi: eth0; ver: ip -br link)" >&2
    exit 1
fi

echo "== 1. Desactivar NTP (si no, compite con PTP por el reloj) =="
timedatectl set-ntp false 2>/dev/null && echo "   systemd-timesyncd desactivado"
for s in chrony chronyd ntp ntpd; do
    if systemctl is-active --quiet "$s" 2>/dev/null; then
        systemctl stop "$s" && echo "   $s detenido"
    fi
done

echo "== 2. Gobernador de CPU en 'performance' =="
if ls /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor >/dev/null 2>&1; then
    for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
        echo performance > "$g"
    done
    echo "   $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor) en todos los núcleos"
else
    echo "   (este equipo no expone cpufreq; se omite)"
fi

echo "== 3. Detener tareas en segundo plano =="
for u in unattended-upgrades apt-daily.timer apt-daily-upgrade.timer snapd.service snapd.socket \
         man-db.timer fwupd-refresh.timer motd-news.timer; do
    if systemctl is-active --quiet "$u" 2>/dev/null; then
        systemctl stop "$u" && echo "   $u detenido"
    fi
done

echo "== 4. Estados de reposo profundo de la CPU =="
# Despertar de C2/C3 añade decenas o cientos de µs a los timestamps por software
# (PTP) y a la recepción de mensajes. Se dejan solo los estados con latencia <= 2 µs.
if command -v cpupower >/dev/null; then
    cpupower idle-set -D 2 >/dev/null 2>&1 && echo "   Estados con latencia > 2 µs desactivados"
    cpupower idle-info 2>/dev/null | grep -E "^(POLL|C[0-9]+)" | sed 's/^/   /'
else
    echo "   (cpupower no instalado; en la Pi no hace falta, en el PC: sudo pacman -S cpupower)"
fi

echo "== 5. Tarjeta de red (${IFACE}) =="
# Sin ahorro de energía (EEE) ni agrupación de interrupciones: cada paquete
# se atiende de inmediato, lo que reduce la variación de los timestamps.
ethtool --set-eee "$IFACE" eee off >/dev/null 2>&1 && echo "   EEE desactivado" \
    || echo "   EEE: no soportado o ya desactivado"
ethtool -C "$IFACE" rx-usecs 0 >/dev/null 2>&1 || true
ethtool -C "$IFACE" rx-frames 1 >/dev/null 2>&1 || true
ethtool -C "$IFACE" tx-frames 1 >/dev/null 2>&1 || true
ethtool -c "$IFACE" 2>/dev/null | grep -E "^(rx-usecs|rx-frames|tx-usecs|tx-frames):" | sed 's/^/   /'

echo "== 6. Estado =="
echo "   Reloj NTP sincronizado: $(timedatectl show -p NTPSynchronized --value 2>/dev/null)"
echo "   Carga: $(cut -d' ' -f1-3 /proc/loadavg)"
if [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
    echo "   Temperatura: $(( $(cat /sys/class/thermal/thermal_zone0/temp) / 1000 )) °C"
fi
echo "Listo. Ahora arranca ptp4l (ptp/iniciar_ptp.sh)."
