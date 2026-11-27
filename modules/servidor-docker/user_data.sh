#!/bin/bash
# Arranque de la instancia: solo Docker. El agente de SSM ya viene en Amazon Linux 2023.
set -euxo pipefail
dnf install -y docker
systemctl enable --now docker
mkdir -p /opt/despliegue
echo "listo $(date -u +%FT%TZ)" > /opt/despliegue/arranque.txt
