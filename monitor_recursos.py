#!/usr/bin/env python3
# ==============================================================================
#  monitor_recursos.py — Monitor de recursos del contenedor publicador (Pi)
#
#  Uso: python3 monitor_recursos.py <contenedor> <salida.csv> [intervalo_s] [nucleo]
#
#  Lee directamente los contadores del cgroup del contenedor en lugar de usar
#  `docker stats` (que tarda 1-2 s por lectura). Con intervalo de 0,2 s se
#  obtienen ~5 muestras por segundo.
#
#  Columnas:
#    Timestamp  hora del sistema (epoch, segundos con decimales)
#    CPU(%)     uso de CPU del contenedor en el intervalo, en % de UN núcleo
#               (100 % = un núcleo completo; el contenedor está fijado a uno)
#    RAM(MB)    memoria del contenedor en MiB, calculada como docker stats:
#               memory.current - inactive_file (si el controlador de memoria
#               no está habilitado, suma del VmRSS de sus procesos)
#    Freq_MHz   frecuencia actual del núcleo indicado
#    Temp_C     temperatura del SoC
#
#  El monitor espera a que el contenedor exista y termina solo cuando el
#  contenedor desaparece o al recibir SIGTERM/SIGINT.
# ==============================================================================
import glob
import os
import signal
import subprocess
import sys
import time

if len(sys.argv) < 3:
    print(__doc__ or "Uso: monitor_recursos.py <contenedor> <salida.csv> [intervalo_s] [nucleo]",
          file=sys.stderr)
    sys.exit(1)

CONTENEDOR = sys.argv[1]
SALIDA = sys.argv[2]
INTERVALO = float(sys.argv[3]) if len(sys.argv) > 3 else 0.2
NUCLEO = sys.argv[4] if len(sys.argv) > 4 else "0"
ESPERA_MAX_S = 120

detener = False


def _parar(signum, frame):
    global detener
    detener = True


signal.signal(signal.SIGTERM, _parar)
signal.signal(signal.SIGINT, _parar)


def leer(ruta, defecto=None):
    try:
        with open(ruta) as f:
            return f.read().strip()
    except OSError:
        return defecto


def id_contenedor():
    r = subprocess.run(["docker", "inspect", "-f", "{{.Id}}", CONTENEDOR],
                       capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def buscar_cgroup(cid):
    candidatos = [
        f"/sys/fs/cgroup/system.slice/docker-{cid}.scope",   # cgroup v2 + systemd
        f"/sys/fs/cgroup/docker/{cid}",                       # cgroup v2 + cgroupfs
    ]
    for c in candidatos:
        if os.path.isdir(c):
            return c
    encontrados = glob.glob(f"/sys/fs/cgroup/**/*{cid}*", recursive=True)
    dirs = [e for e in encontrados if os.path.isdir(e)]
    return dirs[0] if dirs else None


def uso_cpu_us(cg):
    stat = leer(os.path.join(cg, "cpu.stat"))
    if stat:
        for linea in stat.splitlines():
            k, v = linea.split()
            if k == "usage_usec":
                return int(v)
    return None


def rss_procesos_mb(cg):
    """Alternativa si el controlador de memoria del cgroup no está habilitado:
    suma el VmRSS de los procesos del contenedor."""
    total_kb = 0
    for pid in (leer(os.path.join(cg, "cgroup.procs"), "") or "").split():
        estado = leer(f"/proc/{pid}/status", "")
        for linea in estado.splitlines():
            if linea.startswith("VmRSS:"):
                total_kb += int(linea.split()[1])
                break
    return total_kb / 1024


def memoria_mb(cg):
    actual = leer(os.path.join(cg, "memory.current"))
    if actual is None:
        return rss_procesos_mb(cg)
    inactivo = 0
    stat = leer(os.path.join(cg, "memory.stat"), "")
    for linea in stat.splitlines():
        k, v = linea.split()
        if k == "inactive_file":
            inactivo = int(v)
            break
    return (int(actual) - inactivo) / (1024 * 1024)


def frecuencia_mhz():
    v = leer(f"/sys/devices/system/cpu/cpu{NUCLEO}/cpufreq/scaling_cur_freq")
    return int(v) / 1000 if v else float("nan")


def temperatura_c():
    v = leer("/sys/class/thermal/thermal_zone0/temp")
    return int(v) / 1000 if v else float("nan")


# --- 1. Esperar al contenedor ---
inicio = time.time()
cg = None
while not detener and time.time() - inicio < ESPERA_MAX_S:
    cid = id_contenedor()
    if cid:
        cg = buscar_cgroup(cid)
        if cg:
            break
    time.sleep(0.05)

if cg is None:
    print(f"[monitor] No se encontró el contenedor '{CONTENEDOR}' ni su cgroup.", file=sys.stderr)
    sys.exit(2)

# --- 2. Muestreo ---
with open(SALIDA, "w", buffering=1) as f:
    f.write("Timestamp,CPU(%),RAM(MB),Freq_MHz,Temp_C\n")
    uso_prev = uso_cpu_us(cg)
    t_prev = time.monotonic()
    while not detener:
        time.sleep(INTERVALO)
        if not os.path.isdir(cg):
            break  # el contenedor terminó
        uso = uso_cpu_us(cg)
        t = time.monotonic()
        mem = memoria_mb(cg)
        if uso is None or uso_prev is None:
            break
        cpu = 100.0 * (uso - uso_prev) / ((t - t_prev) * 1e6)
        uso_prev, t_prev = uso, t
        f.write(f"{time.time():.3f},{cpu:.2f},{mem:.2f},{frecuencia_mhz():.0f},{temperatura_c():.1f}\n")
