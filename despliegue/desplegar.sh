#!/usr/bin/env bash
# Corre DENTRO del servidor (lo envía GitHub Actions por SSM). No hace falta editarlo:
# lo propio de tu proyecto está en contenedor.conf, contenedor.env y comprobacion.sh.
#
#   desplegar.sh REGISTRO VERSION MODO REGION
#     MODO = completa    → comprobacion.sh (una operación real)    [por defecto]
#            solo-salud  → solo RUTA_SALUD responde 200             [para ver por qué NO basta]
#
# Estrategia: RECREAR con reversión automática. Para el contenedor actual, arranca el nuevo,
# lo comprueba y, si falla, vuelve a la ÚLTIMA VERSIÓN QUE PASÓ LA COMPROBACIÓN COMPLETA.
set -u
REGISTRO="$1"; VERSION="$2"; MODO="${3:-completa}"; REGION="$4"
AQUI="$(cd "$(dirname "$0")" && pwd)"
source "$AQUI/contenedor.conf"
ESTADO=/opt/despliegue            # aquí la instancia recuerda qué corre y qué fue verificado
mkdir -p "$ESTADO"

ACTIVA=$(cat "$ESTADO/version-activa" 2>/dev/null || echo "ninguna")
BUENA=$(cat "$ESTADO/version-verificada" 2>/dev/null || echo "")
registrar() { echo "$(date -u +%FT%TZ)  $1" >> "$ESTADO/historial.log"; }
# Al terminar, pase lo que pase: qué quedó corriendo y los últimos movimientos.
cierre() {
  echo "── Después"
  echo "  versión activa      $(cat "$ESTADO/version-activa" 2>/dev/null || echo ninguna)"
  echo "  contenedor          $(docker inspect -f '{{.Config.Image}}  ({{.State.Status}})' "$NOMBRE" 2>/dev/null || echo ninguno)"
  echo "── Historial (últimos 5)"
  tail -5 "$ESTADO/historial.log" 2>/dev/null | sed 's/^/  /'
}
trap cierre EXIT

echo "── Antes"
echo "  versión activa      $ACTIVA"
echo "  última verificada   ${BUENA:-ninguna}"
echo "  versión pedida      $VERSION   (comprobación: $MODO)"

# 1) Bajar la imagen. Si no existe, no se toca nada de lo que corre.
echo "── 1. Bajar $REGISTRO:$VERSION"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "${REGISTRO%%/*}" >/dev/null \
  || { echo "  ✘ no pude iniciar sesión en ECR"; exit 2; }
docker pull -q "$REGISTRO:$VERSION" \
  || { echo "  ✘ la imagen no existe. NADA cambió: sigue $ACTIVA"; registrar "$VERSION  imagen-inexistente  sigue $ACTIVA"; exit 2; }

arrancar() {  # $1 = versión
  docker rm -f "$NOMBRE" >/dev/null 2>&1
  local datos=(); [ -n "$RUTA_DATOS" ] && datos=(-v "$NOMBRE-datos:$RUTA_DATOS")
  docker run -d --name "$NOMBRE" --restart unless-stopped -p 80:"$PUERTO_CONTENEDOR" \
    --env-file "$AQUI/contenedor.env" "${datos[@]}" \
    --label "version=$1" "$REGISTRO:$1" >/dev/null
}

comprobar() {  # $1 = modo. Devuelve 0 si la versión pasa.
  local i
  for i in $(seq 1 "$ESPERA_ARRANQUE"); do
    curl -fs "http://localhost$RUTA_SALUD" >/dev/null 2>&1 && break; sleep 1
  done
  local salud; salud=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost$RUTA_SALUD")
  echo "  salud     GET $RUTA_SALUD → $salud  $(curl -s "http://localhost$RUTA_SALUD" | head -c 100)"
  [ "$salud" = "200" ] || return 1
  [ "$1" = "solo-salud" ] && { echo "  (modo solo-salud: no se probó ninguna operación real)"; return 0; }
  bash "$AQUI/comprobacion.sh" "http://localhost"
}

# 2) Cambiar y comprobar.
echo "── 2. Arrancar $VERSION y comprobar"
arrancar "$VERSION"
if comprobar "$MODO"; then
  echo "$VERSION" > "$ESTADO/version-activa"
  if [ "$MODO" = "completa" ]; then
    echo "$VERSION" > "$ESTADO/version-verificada"
    registrar "$VERSION  desplegada  verificada"
    echo "RESULTADO desplegada $VERSION (verificada con una operación real)"
  else
    registrar "$VERSION  desplegada  SIN verificar (solo-salud)"
    echo "RESULTADO desplegada $VERSION (solo salud: NO se verificó que funcione)"
  fi
  exit 0
fi

# 3) Falló: evidencia y reversión.
echo "── 3. $VERSION NO pasó la comprobación. Registros del contenedor:"
docker logs --tail 15 "$NOMBRE" 2>&1 | sed 's/^/  │ /'
if [ -z "$BUENA" ]; then
  registrar "$VERSION  falló  sin versión verificada a la cual volver"
  echo "RESULTADO falló $VERSION y no hay versión verificada a la cual volver"
  exit 1
fi
echo "── 4. Revertir a $BUENA (última versión verificada)"
arrancar "$BUENA"
if comprobar completa; then
  echo "$BUENA" > "$ESTADO/version-activa"
  registrar "$VERSION  falló  revertida a $BUENA"
  echo "RESULTADO falló $VERSION · revertida a $BUENA (comprobada de nuevo)"
else
  registrar "$VERSION  falló  la reversión a $BUENA TAMBIÉN falló"
  echo "RESULTADO falló $VERSION · la reversión a $BUENA TAMBIÉN falló: revisa datos y dependencias"
fi
exit 1
