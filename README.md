# **DDS-Security-Lab: Benchmarking de Seguridad en Sistemas IoT**

Este laboratorio evalúa el impacto de los perfiles de seguridad del estándar **DDS Security v1.1** sobre el rendimiento (latencia unidireccional y consumo de recursos) en una arquitectura distribuida que conecta un PC con Linux y un dispositivo embebido ARM (Raspberry Pi 4 Model B), usando eProsima Fast DDS.

## **Arquitectura del Laboratorio**

### **1. Topología**
El experimento utiliza dos nodos físicos conectados por Ethernet punto a punto (red aislada, direccionamiento estático):

| Nodo | Hardware | Rol DDS | Qué se mide |
| :--- | :--- | :--- | :--- |
| Raspberry Pi (`10.0.0.2`) | Raspberry Pi 4 Model B (Cortex-A72) | **Publicador**: genera, protege (firma/cifra) y envía los mensajes | CPU, RAM, frecuencia y temperatura del contenedor publicador |
| PC (`10.0.0.1`) | PC con Linux | **Suscriptor** y orquestador del experimento | Latencia unidireccional de cada mensaje |

### **2. Perfiles de Seguridad**
Los cuatro escenarios son **perfiles acumulativos**, no mecanismos aislados. La infraestructura de clave pública (PKI) usa **RSA-2048** (certificados X.509 firmados con SHA-256). En todos los escenarios con seguridad se cargan los tres plugins integrados de Fast DDS (`builtin.PKI-DH`, `builtin.Access-Permissions`, `builtin.AES-GCM-GMAC`); lo que cambia entre escenarios es el documento de gobernanza (`security/xml/gov_<escenario>.xml`):

| Política (gobernanza) | `none` | `auth` | `encrypt` | `access` |
| :--- | :---: | :---: | :---: | :---: |
| Autenticación mutua PKI-DH | ❌ | ✅ | ✅ | ✅ |
| `allow_unauthenticated_participants` | — | `false` | `false` | `false` |
| `enable_join_access_control` | — | `true` | `true` | `true` |
| `discovery_protection_kind` | — | `SIGN` | `ENCRYPT` | `ENCRYPT` |
| `liveliness_protection_kind` | — | `SIGN` | `ENCRYPT` | `ENCRYPT` |
| `rtps_protection_kind` | — | `NONE` | `ENCRYPT` | `ENCRYPT` |
| `metadata_protection_kind` (tópico) | — | `NONE` | `ENCRYPT` | `ENCRYPT` |
| `data_protection_kind` (tópico) | — | `NONE` | `ENCRYPT` | `ENCRYPT` |
| `enable_read_access_control` / `enable_write_access_control` | — | `false` | `false` | `true` |

La diferencia entre `encrypt` y `access` es únicamente la verificación de permisos de lectura/escritura por tópico.

## **Implementación Técnica**

* **Latencia unidireccional (extremo a extremo, a nivel de aplicación):** el publicador toma una marca de tiempo con `std::chrono::high_resolution_clock` justo antes de `writer_->write()` y la inserta en el mensaje; el suscriptor toma otra en `on_data_available()`. La diferencia incluye serialización, protección criptográfica en la Pi, transporte, verificación/descifrado en el PC y deserialización. En Linux, `high_resolution_clock` es `CLOCK_REALTIME`, el reloj que sincroniza PTP en cada host (los contenedores comparten el reloj del host). El desfase residual entre relojes se suma a la latencia, por eso se registra el estado de PTP durante toda la campaña.
* **Salida del suscriptor:** `SeqNum,PayloadBytes,Tx_us,Rx_us,Latency_us`. La latencia se calcula con signo: un valor negativo delata un problema de sincronización en lugar de ocultarse. Los huecos en `SeqNum` son mensajes perdidos.
* **Modo de publicación síncrono:** el DataWriter usa `SYNCHRONOUS_PUBLISH_MODE`; `write()` no retorna hasta entregar el mensaje a la pila de red.
* **Interfaz de red única:** con la variable `DDS_INTERFACE_IP`, Fast DDS usa solo el transporte UDPv4 sobre la IP del enlace directo (sin Wi-Fi, `docker0` ni memoria compartida).
* **Monitoreo de recursos:** `monitor_recursos.py` lee en la Pi los contadores del cgroup del contenedor publicador (~5 muestras por segundo): CPU en % de un núcleo, RAM en MiB, frecuencia y temperatura del SoC.
* **Sincronización:** PTP (linuxptp) con el PC como maestro y la Pi como esclavo, con timestamping por software (la Pi 4 no lo tiene por hardware). El registro de `ptp4l` se guarda con marcas de tiempo para cruzarlo con cada corrida.

## **Gestión de Material Criptográfico**

* Las claves privadas, certificados y documentos firmados (`security/pki/`, `security/signed/`) **no se versionan** (están en `.gitignore`) y **no se incluyen en la imagen Docker** (están en `.dockerignore`).
* Se generan localmente con `generate_security_artifacts.sh` y se montan en los contenedores en **solo lectura** al ejecutar (`-v ./security:/app/security:ro`).
* Una versión anterior de este repositorio publicó claves privadas de laboratorio. Esas credenciales se consideran comprometidas: se eliminaron del historial de Git, se generó una CA nueva y no deben reutilizarse.

## **Requisitos**

* PC con Linux nativo y Raspberry Pi 4 con Ubuntu Server, unidos por un cable Ethernet directo.
* Docker, linuxptp, git y rsync en ambos equipos; Python 3 en el PC para el análisis.
* SSH sin contraseña del PC a la Pi.

> En Docker Desktop (macOS/Windows) `--net=host` y `--cpuset-cpus` no se comportan igual que en Linux, por lo que el PC debe ejecutar Linux.

### **Versiones utilizadas**

| Componente | Versión |
| :--- | :--- |
| Imagen base | Ubuntu 22.04 |
| ROS 2 (paquetes de Fast DDS) | Humble |
| Fast DDS (`ros-humble-fastrtps`) | _completar_ |
| Fast CDR (`ros-humble-fastcdr`) | _completar_ |
| OpenSSL (`libssl-dev`) | _completar_ |
| Docker (PC / Pi) | _completar_ |
| Sistema operativo del PC / de la Pi | _completar_ |

Para obtener las versiones de la imagen:
```bash
docker run --rm dds-lab bash -c "dpkg -l | grep -E 'fastrtps|fastcdr|libssl-dev' ; openssl version"
```

## **Instalación y ejecución**

La guía completa, desde una Raspberry Pi con Ubuntu Server recién instalado hasta la campaña respaldada, está en [`docs/GUIA_EJECUCION.md`](docs/GUIA_EJECUCION.md). Resumen:

```bash
# PC: generar PKI y copiarla a la Pi
bash generate_security_artifacts.sh
./scripts/sincronizar_seguridad.sh

# PC y Pi: imagen
docker build -t dds-lab .

# PC y Pi, en cada sesión
sudo ./scripts/preparar_host.sh <iface>                # enp42s0 en el PC, eth0 en la Pi
sudo ./ptp/iniciar_ptp.sh master <iface_pc>    # en el PC
sudo ./ptp/iniciar_ptp.sh slave eth0           # en la Pi

# PC: prueba corta y campaña
./run_benchmark.sh --prueba
./run_benchmark.sh
```

Toda la configuración del experimento (IPs, usuario, interfaces, corridas, payloads, orden aleatorio) está en `lab.conf`.

## **Estructura del Proyecto**

- `payloadPubSubMain.cxx`: punto de entrada (modo publicador o suscriptor).
- `payloadPublisher.cxx` / `payloadSubscriber.cxx`: nodos DDS y medición de latencia.
- `payload.idl`: tipo de datos (número de secuencia, marca de tiempo y carga útil variable).
- `security/SecurityConfig.cxx`: configuración de los plugins de seguridad y validación de archivos.
- `security/xml/`: documentos de gobernanza y permisos (sin firmar).
- `network/NetworkConfig.cxx`: restricción del tráfico DDS a la interfaz del laboratorio.
- `generate_security_artifacts.sh`: generación de la PKI (RSA-2048) y firma S/MIME de los XML.
- `lab.conf`: configuración del experimento.
- `run_benchmark.sh`: orquestador de la campaña (se ejecuta en el PC).
- `monitor_recursos.py`: monitor de recursos en la Raspberry Pi.
- `ptp/`: configuración de ptp4l y scripts para arrancarlo y revisar la sincronización.
- `scripts/`: preparación de los equipos y copia de la PKI a la Pi.
- `results.ipynb`: análisis por corrida, intervalos de confianza y pruebas estadísticas.
- `Dockerfile`: entorno reproducible basado en Ubuntu 22.04 y Fast DDS (ROS 2 Humble).
- `docs/GUIA_EJECUCION.md`: guía paso a paso.
