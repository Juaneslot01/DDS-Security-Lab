# Guía de instalación y ejecución del laboratorio

Esta guía lleva el laboratorio desde cero (Raspberry Pi con Ubuntu Server recién instalado y un PC con Linux) hasta tener la campaña completa medida y respaldada. Los comandos del PC están escritos para **Omarchy** (basado en Arch Linux: `pacman`, `systemd-networkd`/`iwd`, firewall `ufw` activo por defecto).

**Topología:** la Raspberry Pi 4 es el **publicador** y el PC es el **suscriptor**. Ambos se conectan con un cable Ethernet directo (`PC 10.0.0.1 <-> Pi 10.0.0.2`). La Pi no necesita Wi-Fi: durante la instalación el PC le comparte su internet por ese mismo cable. Durante las mediciones el Wi-Fi del PC se apaga.

Convenciones:
- Los bloques marcados **[PC]** se ejecutan en el PC y los marcados **[Pi]** en la Raspberry Pi (por SSH desde el PC, una vez configurado).
- En los ejemplos el usuario de la Pi es `ubuntu`. Si en Raspberry Pi Imager creaste otro usuario, reemplázalo en todos los comandos y en `lab.conf`.

---

## 0. Antes de empezar

- Usa la fuente de alimentación oficial de la Pi 4 (5,1 V / 3 A). Con una fuente débil la Pi reduce su frecuencia por bajo voltaje y eso altera las mediciones.
- Pon disipador (y ventilador si tienes) a la Pi. El análisis registra temperatura y frecuencia, pero es mejor evitar el throttling.
- El PC necesita internet por Wi-Fi mientras haces la instalación.

---

## 1. Red del PC (Omarchy con NetworkManager)

El puerto Ethernet del PC tendrá la IP fija `10.0.0.1` en modo **compartido**: NetworkManager le entrega una IP a la Pi (DHCP) y le comparte el internet del Wi-Fi (NAT) por el cable. En los comandos, `enp42s0` es la interfaz Ethernet y `wlp41s0` la Wi-Fi; compruébalo con `ip -br link`.

**[PC]**

1. El modo compartido necesita `dnsmasq`:
   ```bash
   sudo pacman -S --needed dnsmasq
   ```
2. Crea la conexión del laboratorio. Queda con `autoconnect no` a propósito: como reparte IPs, no debe activarse sola si algún día conectas ese puerto al router de tu casa.
   ```bash
   sudo nmcli con add type ethernet ifname enp42s0 con-name lab-dds \
        ipv4.method shared ipv4.addresses 10.0.0.1/24 \
        ipv6.method disabled connection.autoconnect no
   ```
3. **Firewall.** Omarchy trae `ufw` activo y bloquea todo lo que entra salvo SSH. Permite el tráfico que llega por el puerto Ethernet (DHCP, PTP en UDP 319/320 y DDS en UDP 7400 en adelante) y el reenvío de la Pi hacia internet por el Wi-Fi:
   ```bash
   sudo ufw allow in on enp42s0
   sudo ufw route allow in on enp42s0 out on wlp41s0
   sudo ufw status
   ```
   Las reglas solo afectan al puerto Ethernet.
4. Desconecta el cable del router (si estaba ahí), conéctalo entre el PC y la Pi, y activa la conexión:
   ```bash
   sudo nmcli con up lab-dds
   ip -br addr show enp42s0        # debe mostrar 10.0.0.1/24
   ```
   Cada vez que reinicies el PC, vuelve a ejecutar `sudo nmcli con up lab-dds`.

---

## 2. Primer acceso a la Raspberry Pi por el cable

1. Conecta el cable entre el PC y la Pi y enciende la Pi. Espera 2 o 3 minutos (el primer arranque de Ubuntu Server tarda).
2. **[PC]** Busca la IP que el PC le dio a la Pi (estará en la red `10.0.0.x`):
   ```bash
   cat /var/lib/NetworkManager/dnsmasq-enp42s0.leases   # la Pi aparece con su IP y nombre
   ip neigh show dev enp42s0                            # alternativa
   ```
   Si no aparece, instala `nmap` (`sudo pacman -S nmap`) y ejecuta `sudo nmap -sn 10.0.0.0/24`.
3. **[PC]** Conéctate (reemplaza la IP):
   ```bash
   ssh ubuntu@10.0.0.XX
   ```
   Acepta la huella con `yes`. Si no configuraste usuario en Raspberry Pi Imager, el usuario es `ubuntu` y la contraseña `ubuntu`; te pedirá cambiarla y cerrará la sesión, así que vuelve a conectarte.
4. **[Pi]** Comprueba que tiene internet a través del PC:
   ```bash
   ping -c 3 google.com
   ```

Si no logras verla por el cable, conecta un monitor (micro-HDMI) y un teclado a la Pi, inicia sesión ahí y continúa con la sección 3.

---

## 3. IP fija en la Raspberry Pi

Para las mediciones la Pi debe tener siempre la misma IP (`10.0.0.2`) y seguir saliendo a internet a través del PC.

**[Pi]**

1. Evita que cloud-init reescriba la configuración de red:
   ```bash
   echo 'network: {config: disabled}' | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
   ```
2. Crea el archivo de red:
   ```bash
   sudo tee /etc/netplan/60-lab.yaml > /dev/null <<'CFG'
   network:
     version: 2
     ethernets:
       eth0:
         dhcp4: false
         addresses: [10.0.0.2/24]
         routes:
           - to: default
             via: 10.0.0.1
         nameservers:
           addresses: [1.1.1.1, 8.8.8.8]
   CFG
   sudo chmod 600 /etc/netplan/*.yaml
   sudo netplan apply
   ```
   La sesión SSH se corta porque la Pi cambió de IP. Es lo esperado.
3. **[PC]** Vuelve a entrar con la IP definitiva y comprueba internet:
   ```bash
   ssh ubuntu@10.0.0.2
   ping -c 3 google.com
   ```

---

## 4. SSH sin contraseña del PC a la Pi

El orquestador necesita entrar a la Pi sin pedir contraseña.

**[PC]**
```bash
ssh-keygen -t ed25519            # Enter en todas las preguntas
ssh-copy-id ubuntu@10.0.0.2      # pide la contraseña de la Pi una última vez
ssh ubuntu@10.0.0.2 hostname     # debe responder sin pedir contraseña
```

Desde ahora, para trabajar en la Pi: `ssh ubuntu@10.0.0.2`.

---

## 5. Instalar el software

### [Pi]
```bash
sudo apt update && sudo apt full-upgrade -y
sudo apt install -y git docker.io linuxptp ethtool rsync python3
sudo apt install -y docker-buildx || true
sudo usermod -aG docker $USER
sudo reboot
```
Tras el reinicio, vuelve a entrar (`ssh ubuntu@10.0.0.2`) y comprueba:
```bash
docker run --rm hello-world
cat /sys/fs/cgroup/cgroup.controllers    # debería incluir "memory"
```
Si `memory` no aparece, habilítalo (necesario para medir la RAM del contenedor):
```bash
sudo sed -i '1 s/$/ cgroup_enable=memory cgroup_memory=1/' /boot/firmware/cmdline.txt
sudo reboot
```

### [PC] (Omarchy / Arch)
```bash
sudo pacman -Syu
sudo pacman -S --needed git docker docker-buildx linuxptp ethtool rsync openssl python tmux openssh cpupower
sudo systemctl enable --now docker
sudo usermod -aG docker $USER
```
Cierra sesión y vuelve a entrar (o reinicia) para que el grupo `docker` tenga efecto. Comprueba con `docker run --rm hello-world`.

---

## 6. Repositorio y artefactos de seguridad

### [PC]
```bash
cd ~
git clone https://github.com/Juaneslot01/DDS-Security-Lab.git
cd DDS-Security-Lab
```
Edita `lab.conf` y ajusta como mínimo:
- `PI_USER` (usuario de la Pi),
- `PC_IFACE` (la interfaz Ethernet del paso 3).

Genera la PKI (CA nueva, RSA-2048) y los documentos firmados:
```bash
bash generate_security_artifacts.sh
```

### [Pi]
```bash
cd ~
git clone https://github.com/Juaneslot01/DDS-Security-Lab.git
```

### [PC] Copiar la PKI a la Pi
```bash
./scripts/sincronizar_seguridad.sh      # termina con "OK: el PC y la Pi comparten la misma CA"
```

---

## 7. Construir la imagen Docker (en los dos equipos)

**[PC]** y **[Pi]**, dentro de `~/DDS-Security-Lab`:
```bash
docker build -t dds-lab .
```
En el PC tarda unos minutos; en la Pi puede tardar entre 15 y 30 minutos.

Comprueba que la imagen no contiene claves (debe mostrar solo `SecurityConfig.*` y `xml`):
```bash
docker run --rm dds-lab ls /app/security
```

Cada vez que hagas `git pull` con cambios en el código C++, vuelve a construir la imagen en ambos equipos.

---

## 8. Preparar cada sesión de medición

Hazlo cada vez que enciendas los equipos (los cambios no son permanentes).

1. **[PC]** y **[Pi]** (el argumento es la interfaz del cable directo):
   ```bash
   cd ~/DDS-Security-Lab
   sudo ./scripts/preparar_host.sh enp42s0     # en el PC
   sudo ./scripts/preparar_host.sh eth0        # en la Pi
   ```
   Desactiva NTP (para que no compita con PTP), fija el gobernador de CPU en `performance`, detiene tareas en segundo plano, desactiva los estados de reposo profundo de la CPU (C2/C3) y, en la tarjeta de red, el ahorro de energía (EEE) y la agrupación de interrupciones. En el PC necesita `cpupower` (`sudo pacman -S cpupower`).

2. **[PC]** Arranca el reloj maestro PTP (usa tu interfaz):
   ```bash
   sudo ./ptp/iniciar_ptp.sh master enp42s0
   ```

3. **[Pi]** Arranca el esclavo PTP:
   ```bash
   sudo ./ptp/iniciar_ptp.sh slave eth0
   ```

4. **[Pi]** Espera 1 o 2 minutos y revisa la sincronización:
   ```bash
   ./ptp/estado_ptp.sh
   ```
   Espera unos 5 minutos y revisa la ventana completa con `./ptp/estado_ptp.sh 300`. Con los ajustes del paso 1, el `rms medio` debe quedar en unos pocos microsegundos (en las pruebas iniciales: ~4 µs) y el `delay` estable. La Pi 4 no tiene timestamping por hardware, así que la sincronización es por software (lo dice la sección `#` al inicio del registro, con la salida de `ethtool -T`). Ese valor de rms es la precisión que se reporta en la tesis.

5. **[PC]** Apaga el Wi-Fi del PC 
   ```bash
   sudo ip link set wlp41s0 down
   ```
   Para volver a encenderlo al terminar: `sudo ip link set wlp41s0 up`.

---

## 9. Prueba corta

**[PC]**
```bash
cd ~/DDS-Security-Lab
./run_benchmark.sh --prueba
```
Hace una corrida corta (2000 mensajes, 1 KB) de cada escenario en `resultados/campana2_prueba/`. Revisa:
```bash
cat resultados/campana2_prueba/metadata/corridas.csv          # 4 filas con estado "ok" y recibidas=2000
head -3 resultados/campana2_prueba/latencia/Latencia_none_1024B_run1.csv
head -3 resultados/campana2_prueba/recursos/Recursos_none_1024B_run1.csv
cat resultados/campana2_prueba/metadata/versiones.txt
```
Si las latencias del escenario `none` salen negativas o de varios milisegundos, PTP no está bien sincronizado: vuelve al paso 8.

---

## 10. Campaña completa

**[PC]** Usa `tmux` para que la campaña siga aunque se cierre la terminal:
```bash
cd ~/DDS-Security-Lab
tmux new -s dds
./run_benchmark.sh
```
- Para salir de tmux sin detenerla: `Ctrl+b` y luego `d`.
- Para volver: `tmux attach -t dds`.
- Para ver el avance desde otra terminal: `tail -f resultados/campana2/metadata/corridas.csv`.

La campaña son 360 corridas (4 escenarios × 3 payloads × 30 repeticiones) en orden aleatorio con semilla fija. Calcula entre 4 y 6 horas. No uses el PC para otras tareas mientras corre.

Si se interrumpe (corte de luz, error), repite la preparación del paso 8 y vuelve a lanzar `./run_benchmark.sh`: continúa con las corridas pendientes.

---

## 11. Al terminar

1. El script crea `resultados/campana2_<fecha>.tar.gz`. **Súbelo de inmediato a la nube** (Drive, OneDrive) y guarda otra copia fuera del PC.
2. **[PC]** Vuelve a encender el Wi-Fi: `sudo ip link set wlp41s0 up`.
3. **[PC]** Análisis:
   ```bash
   python3 -m venv venv
   source venv/bin/activate
   pip install -r requirements.txt
   jupyter notebook results.ipynb
   ```
   En la primera celda, `CAMPANA = "campana2"`. Las tablas y gráficas quedan en `resultados/campana2/analisis/`.

Para el profesor: la carpeta `resultados/campana2/` contiene los CSV de latencia y de recursos de cada corrida, los registros de PTP y los metadatos (versiones, plan, registro de corridas y commit del código).

---

## Problemas frecuentes

| Síntoma | Causa probable | Solución |
| :--- | :--- | :--- |
| `permission denied ... docker.sock` | El usuario aún no está en el grupo `docker` | Cerrar sesión y volver a entrar |
| `ssh` pide contraseña o el script dice "No hay conexión SSH" | Falta la llave | `ssh-copy-id ubuntu@10.0.0.2` |
| El suscriptor no recibe nada en `auth`/`encrypt`/`access` | CAs distintas en PC y Pi | `./scripts/sincronizar_seguridad.sh` |
| Error de OpenSSL al leer `*_key.pem` | El UID del usuario del host no es 1000 | Comprobar con `id -u`; en ese caso, avisar para ajustar los `docker run` |
| `estado_ptp.sh` no muestra rms | ptp4l aún no se enganchó o `ufw` del PC bloquea UDP 319/320 | Esperar 1 min; revisar las reglas `ufw` del paso 1.3 |
| La prueba corta da `sin_datos` o el suscriptor nunca hace match | `ufw` del PC bloquea el tráfico DDS | Revisar las reglas `ufw` del paso 1.3 (`sudo ufw status`) |
| Latencias negativas | Relojes desincronizados | Revisar NTP desactivado y ptp4l en ambos (paso 8) |
| La Pi no tiene internet durante la instalación | El Wi-Fi del PC está apagado o falta la regla `ufw route` | Encender el Wi-Fi del PC y revisar el paso 1.3; como alternativa, conectar la Pi un momento al router |
| `dmesg` muestra "Undervoltage detected" | Fuente insuficiente | Cambiar a la fuente oficial y repetir las corridas afectadas |
