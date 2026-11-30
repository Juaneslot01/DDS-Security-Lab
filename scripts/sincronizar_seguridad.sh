#!/usr/bin/env bash
# ==============================================================================
#  scripts/sincronizar_seguridad.sh — Copia la PKI y los documentos firmados
#  del PC a la Raspberry Pi y comprueba que ambos nodos usan la misma CA.
#
#  Uso (en el PC, desde la raíz del repo):  ./scripts/sincronizar_seguridad.sh
# ==============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source ./lab.conf

[[ -f security/pki/maincacert.pem ]] || { echo "Primero ejecuta: bash generate_security_artifacts.sh" >&2; exit 1; }

ssh "${PI_USER}@${PI_IP}" "mkdir -p ${DIR_PI}/security"
rsync -av --delete security/pki security/signed "${PI_USER}@${PI_IP}:${DIR_PI}/security/"
ssh "${PI_USER}@${PI_IP}" "chmod 600 ${DIR_PI}/security/pki/*_key.pem"

LOCAL=$(sha256sum security/pki/maincacert.pem | cut -d' ' -f1)
REMOTO=$(ssh "${PI_USER}@${PI_IP}" "sha256sum ${DIR_PI}/security/pki/maincacert.pem" | cut -d' ' -f1)
if [[ "$LOCAL" == "$REMOTO" ]]; then
    echo "OK: el PC y la Pi comparten la misma CA (${LOCAL:0:16}...)."
else
    echo "ERROR: la CA de la Pi no coincide con la del PC." >&2
    exit 1
fi
