#!/usr/bin/env bash
# ==============================================================================
#  ptp/estado_ptp.sh — Muestra el estado de sincronización en el esclavo (Pi)
#
#  Uso: ./ptp/estado_ptp.sh [segundos]     (por defecto, últimos 60 s)
#
#  ptp4l imprime cada segundo "rms <ns> max <ns> ...": rms es el error típico
#  del offset respecto al maestro y max el mayor desfase en ese segundo.
# ==============================================================================
set -euo pipefail
export LC_ALL=C

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENTANA="${1:-60}"
LOG="${DIR}/logs/ptp4l_slave_actual.log"

if [[ ! -e "$LOG" ]]; then
    echo "No hay registro del esclavo en ${LOG}. ¿Ejecutaste iniciar_ptp.sh slave en esta máquina?" >&2
    exit 1
fi

if pgrep -x ptp4l >/dev/null; then
    echo "ptp4l: EN EJECUCIÓN"
else
    echo "ptp4l: DETENIDO"
fi

echo "--- Últimas líneas ---"
grep -v '^#' "$LOG" | tail -n 5

echo "--- Resumen de los últimos ${VENTANA} s ---"
AHORA=$(date +%s)
grep -v '^#' "$LOG" | awk -v desde=$((AHORA - VENTANA)) '
    $1 >= desde {
        for (i = 2; i <= NF; i++) {
            if ($i == "rms") { rms = $(i+1); n++; s += rms; if (rms > rmsmax) rmsmax = rms }
            if ($i == "max") { m = $(i+1); if (m > peor) peor = m }
        }
    }
    END {
        if (n == 0) { print "Sin datos de rms todavía (espera ~30 s tras arrancar ptp4l)."; exit }
        printf "rms medio: %.0f ns (%.2f µs) | peor rms: %.0f ns | peor max: %.0f ns (%.2f µs) | %d s con datos\n",
               s/n, s/n/1000, rmsmax, peor, peor/1000, n
    }'
