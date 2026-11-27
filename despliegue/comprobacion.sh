#!/usr/bin/env bash
# ─── LA COMPROBACIÓN DE TU VERSIÓN ─── (reescríbela para tu proyecto)
#
# Debe hacer lo que hace un usuario de verdad y salir con 0 solo si funcionó.
# Aquí: crear una reserva, verla en la lista y borrarla.
# Responde a UNA pregunta: "¿esta versión hace su trabajo?". No a "¿el proceso está vivo?".
#
# Uso: comprobacion.sh URL      (el despliegue la llama con http://localhost)
set -u
URL="${1:?Falta la URL}"
ENTRADA='{"cancha": 3, "hora": "21:00", "nombre": "comprobacion-despliegue"}'

CODIGO=$(curl -s -o /tmp/comprobacion.out -w '%{http_code}' -X POST "$URL/reservas" \
  -H 'Content-Type: application/json' -d "$ENTRADA")
echo "  entrada   POST /reservas cancha=3 hora=21:00"
echo "  esperado  201"
echo "  obtenido  $CODIGO  $(head -c 120 /tmp/comprobacion.out)"
[ "$CODIGO" = "201" ] || exit 1

ID=$(sed -n 's/.*"id": *\([0-9]*\).*/\1/p' /tmp/comprobacion.out)
curl -s "$URL/reservas" | grep -q '"nombre": "comprobacion-despliegue"' \
  || { echo "  la reserva no aparece en GET /reservas"; exit 1; }
curl -s -X DELETE "$URL/reservas/$ID" >/dev/null
echo "  la reserva se creó, se listó y se borró"
