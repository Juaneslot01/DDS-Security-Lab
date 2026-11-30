# Guía de instalación y ejecución del laboratorio

Esta guía lleva el laboratorio desde cero (Raspberry Pi con Ubuntu Server recién instalado y un PC con Linux) hasta tener la campaña completa medida y respaldada. Los comandos del PC están escritos para **Omarchy** (basado en Arch Linux: `pacman`, `systemd-networkd`/`iwd`, firewall `ufw` activo por defecto).

**Topología:** la Raspberry Pi 4 es el **publicador** y el PC es el **suscriptor**. Ambos se conectan con un cable Ethernet directo (`PC 10.0.0.1 <-> Pi 10.0.0.2`). Durante la instalación, cada equipo usa su Wi-Fi para tener internet; durante las mediciones el Wi-Fi se apaga.

Convenciones:
- Los bloques marcados **[PC]** se ejecutan en el PC y los marcados **[Pi]** en la Raspberry Pi (por SSH desde el PC, una vez configurado).
- En los ejemplos el usuario de la Pi es `ubuntu`. Si en Raspberry Pi Imager creaste otro usuario, reemplázalo en todos los comandos y en `lab.conf`.

---

## 0. Antes de empezar

- Usa la fuente de alimentación oficial de la Pi 4 (5,1 V / 3 A). Con una fuente débil la Pi reduce su frecuencia por bajo voltaje y eso altera las mediciones.
- Pon disipador (y ventilador si tienes) a la Pi. El análisis registra temperatura y frecuencia, pero es mejor evitar el throttling.
- Ten a mano el nombre y la contraseña de tu red Wi-Fi.

---

## 1. Primer acceso a la Raspberry Pi

Necesitas entrar a la Pi una primera vez para configurar su red. Hay dos formas.

### Opción A: monitor y teclado (la más sencilla)

1. Conecta monitor (micro-HDMI) y teclado a la Pi y enciéndela.
2. Inicia sesión. Si no configuraste usuario en Raspberry Pi Imager, el usuario es `ubuntu` y la contraseña `ubuntu`; el sistema te pedirá cambiarla en el primer inicio.
3. Sigue con la sección 2 directamente en la Pi.

### Opción B: sin monitor, por el router

1. Conecta la Pi al router con un cable Ethernet y enciéndela. Espera 2 minutos.
2. **[PC]** Busca la IP de la Pi. Puedes verla en la página de administración del router (lista de dispositivos conectados) o escanear la red:
   ```bash
   sudo apt install -y nmap
   ip -br addr                     # mira la IP de tu PC, por ejemplo 192.168.1.37/24
   sudo nmap -sn 192.168.1.0/24    # usa tu red; busca "Raspberry Pi" en el resultado
   ```
3. **[PC]** Conéctate (reemplaza la IP):
   ```bash
   ssh ubuntu@192.168.1.50
   ```
   Acepta la huella con `yes`. Si es el primer inicio, te pedirá cambiar la contraseña y cerrará la sesión; vuelve a conectarte.

---

## 2. Red de la Raspberry Pi

Se configuran dos interfaces: `wlan0` (Wi-Fi, para internet durante la instalación) y `eth0` (IP fija `10.0.0.2`, para el enlace directo con el PC).

**[Pi]**

1. Evita que cloud-init reescriba la configuración de red:
   ```bash
   echo 'network: {config: disabled}' | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
   ```
2. Crea el archivo de red (cambia `MI_WIFI` y `MI_CLAVE`):
   ```bash
   sudo nano /etc/netplan/60-lab.yaml
   ```
   Contenido (respeta los espacios, YAML no admite tabulaciones):
   ```yaml
   network:
     version: 2
     ethernets:
       eth0:
         dhcp4: false
         addresses: [10.0.0.2/24]
     wifis:
       wlan0:
         dhcp4: true
         access-points:
           "MI_WIFI":
             password: "MI_CLAVE"
   ```
3. Aplica:
   ```bash
   sudo chmod 600 /etc/netplan/*.yaml
   sudo netplan apply
   ip -br addr          # eth0 debe mostrar 10.0.0.2/24 y wlan0 una IP de tu red
   ping -c 3 google.com # prueba de internet por Wi-Fi
   ```
   Si llegaste por la **Opción B**, al aplicar se corta la sesión SSH (eth0 deja de usar el router). Desconecta el cable del router y conéctalo directo al PC; seguirás por la sección 3.

---

## 3. Red del PC (Omarchy)

**[PC]**

1. Identifica la interfaz Ethernet del PC (suele llamarse `enp...` o `eno...`):
   ```bash
   ip -br link
   ```
2. Revisa qué gestor de red usa tu instalación:
   ```bash
   systemctl is-active systemd-networkd NetworkManager
   ```
3. **Si `systemd-networkd` está `active`** (lo habitual en Omarchy), crea un archivo con IP fija para esa interfaz (reemplaza `enp0s31f6`). El prefijo `10-` hace que tenga prioridad sobre la configuración cableada por defecto:
   ```bash
   sudo tee /etc/systemd/network/10-lab-dds.network > /dev/null <<'CFG'
   [Match]
   Name=enp0s31f6

   [Network]
   Address=10.0.0.1/24
   LinkLocalAddressing=no
   IPv6AcceptRA=no

   [Link]
   RequiredForOnline=no
   CFG
   sudo systemctl restart systemd-networkd
   ```
   **Si en cambio `NetworkManager` está `active`**:
   ```bash
   sudo nmcli con add type ethernet ifname enp0s31f6 con-name lab-dds \
        ipv4.method manual ipv4.addresses 10.0.0.1/24 ipv6.method disabled
   sudo nmcli con up lab-dds
   ```
4. **Firewall.** Omarchy trae `ufw` activo y bloquea todo el tráfico entrante salvo SSH. Hay que permitir el tráfico que llega desde la Pi por el cable (PTP usa UDP 319/320 y DDS usa UDP 7400 en adelante):
   ```bash
   sudo ufw allow in on enp0s31f6 from 10.0.0.0/24
   sudo ufw status
   ```
   La regla solo abre esa interfaz y esa red, así que no expone el PC en tu Wi-Fi.
5. Conecta el cable directo entre el PC y la Pi, y prueba:
   ```bash
   ip -br addr show enp0s31f6     # debe mostrar 10.0.0.1/24
   ping -c 3 10.0.0.2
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
sudo pacman -S --needed git docker docker-buildx linuxptp ethtool rsync openssl python tmux openssh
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

1. **[PC]** y **[Pi]**:
   ```bash
   cd ~/DDS-Security-Lab
   sudo ./scripts/preparar_host.sh
   ```
   Desactiva NTP (para que no compita con PTP), fija el gobernador de CPU en `performance` y detiene tareas en segundo plano.

2. **[PC]** Arranca el reloj maestro PTP (usa tu interfaz):
   ```bash
   sudo ./ptp/iniciar_ptp.sh master enp0s31f6
   ```

3. **[Pi]** Arranca el esclavo PTP:
   ```bash
   sudo ./ptp/iniciar_ptp.sh slave eth0
   ```

4. **[Pi]** Espera 1 o 2 minutos y revisa la sincronización:
   ```bash
   ./ptp/estado_ptp.sh
   ```
   Debe mostrar `rms medio` del orden de unos pocos microsegundos y mantenerse estable. La Pi 4 no tiene timestamping por hardware, así que la sincronización es por software (lo dice la sección `#` al inicio del registro, con la salida de `ethtool -T`). Ese valor de rms es la precisión que se reporta en la tesis.

5. **[Pi]** Apaga el Wi-Fi (la sesión SSH sigue por el cable):
   ```bash
   sudo ip link set wlan0 down
   ```
   **[PC]** Apaga también el Wi-Fi del PC (reemplaza `wlan0` por el nombre que muestre `ip -br link`):
   ```bash
   sudo ip link set wlan0 down
   ```
   Para volver a encenderlo al terminar: `sudo ip link set wlan0 up`.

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
2. **[Pi]** Vuelve a encender el Wi-Fi si lo necesitas: `sudo ip link set wlan0 up`.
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
| `estado_ptp.sh` no muestra rms | ptp4l aún no se enganchó o `ufw` del PC bloquea UDP 319/320 | Esperar 1 min; revisar la regla `ufw` del paso 3.4 |
| La prueba corta da `sin_datos` o el suscriptor nunca hace match | `ufw` del PC bloquea el tráfico DDS | Revisar la regla `ufw` del paso 3.4 (`sudo ufw status`) |
| Latencias negativas | Relojes desincronizados | Revisar NTP desactivado y ptp4l en ambos (paso 8) |
| `dmesg` muestra "Undervoltage detected" | Fuente insuficiente | Cambiar a la fuente oficial y repetir las corridas afectadas |
