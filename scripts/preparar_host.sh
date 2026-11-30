#!/usr/bin/env bash
# ==============================================================================
#  scripts/preparar_host.sh — Deja el equipo en condiciones de medición
#
#  Uso (en el PC y en la Pi, antes de cada sesión de medición):
#    sudo ./scripts/preparar_host.sh
#
#  Los cambios NO son permanentes: después de reiniciar hay que volver a
#  ejecutar el script (y volver a arrancar ptp4l).
# ==============================================================================
set -uo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecuta con sudo." >&2; exit 1; }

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

echo "== 4. Estado =="
echo "   Reloj NTP sincronizado: $(timedatectl show -p NTPSynchronized --value 2>/dev/null)"
echo "   Carga: $(cut -d' ' -f1-3 /proc/loadavg)"
if [[ -r /sys/class/thermal/thermal_zone0/temp ]]; then
    echo "   Temperatura: $(( $(cat /sys/class/thermal/thermal_zone0/temp) / 1000 )) °C"
fi
echo "Listo. Ahora arranca ptp4l (ptp/iniciar_ptp.sh)."
