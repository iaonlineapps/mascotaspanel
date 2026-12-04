#!/usr/bin/env bash
# Actualiza MascotasPanel a la última versión de GitHub, sin tocar tus datos.
#
# Uso en el servidor (mini PC, Raspberry Pi o cualquier Linux con Docker), por SSH:
#   curl -fsSL https://raw.githubusercontent.com/iaonlineapps/mascotaspanel/main/update.sh | bash
# o, desde la carpeta de MascotasPanel:
#   ./update.sh
#
# Qué hace: busca la carpeta donde está instalado el contenedor "mascotaspanel",
# baja el código nuevo, reconstruye, arranca y te dice la versión.
# No toca .env, docker-compose.yaml ni la carpeta de datos (DATA_DIR).
set -euo pipefail

NAME="MascotasPanel"
REPO="https://github.com/iaonlineapps/mascotaspanel.git"
CONTAINER="mascotaspanel"
PORT_DEFAULT="8093"
URL_PATH="/panel"

say() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }
# Ejecuta como root (con sudo si hace falta)
root() { if [ "$(id -u)" = "0" ]; then "$@"; else sudo "$@"; fi; }
# Ejecuta como el usuario dueño de la carpeta
as_owner() { local u="$1"; shift; if [ "$(id -un)" = "$u" ]; then "$@"; else sudo -u "$u" "$@"; fi; }

main() {
  command -v docker >/dev/null 2>&1 || fail "Docker no está instalado."
  command -v git >/dev/null 2>&1 || fail "Falta git. Instálalo con: sudo apt install -y git"

  # 1. Carpeta de la instalación
  say "Buscando dónde está instalado $NAME"
  local CODE="" here
  if root docker inspect "$CONTAINER" >/dev/null 2>&1; then
    CODE=$(root docker inspect "$CONTAINER" --format '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' 2>/dev/null || true)
  fi
  here=$(pwd)
  if [ -z "$CODE" ] && grep -qs "container_name: $CONTAINER" "$here/docker-compose.yaml"; then
    CODE="$here"
  fi
  { [ -n "$CODE" ] && [ -d "$CODE" ]; } || fail "No encuentro el contenedor \"$CONTAINER\". ¿Está instalado $NAME? Míralo con: sudo docker ps -a"
  echo "Carpeta: $CODE"
  cd "$CODE"
  local OLD NEW PORT IP
  OLD=$(cat app/VERSION 2>/dev/null || echo "?")

  if [ ! -f Dockerfile ]; then
    # Instalación con la imagen ya hecha (CasaOS, Runtipi, image: ghcr.io/...): basta con bajarla
    say "Bajando la imagen nueva"
    root docker compose pull
    root docker compose up -d
  else
    # 2. Código nuevo
    say "Bajando el código nuevo de GitHub"
    local UPDATED="" TMP f
    if [ -d .git ]; then
      # Se baja main y se deja igual que en GitHub (fetch + reset), así no falla aunque el historial de GitHub
      # haya cambiado. No se tocan .env ni los datos (no están en git); tu docker-compose.yaml se guarda y se repone.
      local OWNER G
      OWNER=$(stat -c %U .)
      G() { as_owner "$OWNER" git -c safe.directory="$CODE" "$@"; }
      local KEEP; KEEP=$(mktemp)
      cp -a docker-compose.yaml "$KEEP" 2>/dev/null || true
      if G fetch -q "$REPO" main && G reset -q --hard FETCH_HEAD; then
        UPDATED=1
        G remote set-url origin "$REPO" 2>/dev/null || true
      else
        echo "No he podido bajarlo con git. Copio el código nuevo encima."
      fi
      if [ -s "$KEEP" ]; then root cp "$KEEP" docker-compose.yaml; fi
      rm -f "$KEEP"
    fi
    if [ -z "$UPDATED" ]; then
      TMP=$(mktemp -d)
      git clone -q --depth 1 "$REPO" "$TMP/src"
      root rm -rf app
      root cp -a "$TMP/src/app" app
      for f in Dockerfile requirements.txt entrypoint.sh install.sh update.sh uninstall.sh .env.example .dockerignore; do
        if [ -e "$TMP/src/$f" ]; then root cp -a "$TMP/src/$f" "$f"; fi
      done
      rm -rf "$TMP"
    fi
    root chmod -R a+rX app

    # 3. Reconstruir y arrancar
    say "Reconstruyendo (tarda un par de minutos)"
    root docker compose build
    root docker compose up -d
    root docker image prune -f >/dev/null 2>&1 || true
  fi

  # 4. Versión
  say "Comprobando"
  sleep 3
  NEW=$(root docker exec "$CONTAINER" cat /app/app/VERSION 2>/dev/null || cat app/VERSION 2>/dev/null || echo "?")
  PORT=$(grep -E '^PORT=' .env 2>/dev/null | cut -d= -f2 || true)
  IP=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
  echo
  echo "$NAME actualizado: versión $OLD -> $NEW"
  root docker ps --filter "name=^${CONTAINER}\$" --format 'Estado: {{.Status}}'
  echo "Ábrelo en: http://${IP:-IP-DE-TU-SERVIDOR}:${PORT:-$PORT_DEFAULT}${URL_PATH}"
}

# Todo va dentro de main() y se llama al final, para que "curl ... | bash" lea el script entero antes de empezar
main "$@" </dev/null
