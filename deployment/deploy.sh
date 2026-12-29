#!/usr/bin/env bash
# Déploie UN dépôt CloseIA sur le VPS. L'archive tar.gz du code arrive sur l'entrée standard.
# Installé dans /usr/local/sbin/closeia-deploy et lancé par GitHub Actions via une clé SSH
# limitée à cette seule commande (voir README, « Déploiement automatique »).
set -Eeuo pipefail
umask 022

repo=${1:-}
case "$repo" in
  api-gateway)      service=gateway ;;
  eureka-server)    service=eureka ;;
  closeia-backend)  service=backend ;;
  closeia-frontend) service=frontend ;;
  close-ia-rag)     service=rag ;;
  *) echo "Dépôt inconnu : '$repo'" >&2; exit 2 ;;
esac

base=/opt/closeia
live=$base/$repo
backup=$base/.previous/$repo
compose_dir=$base/api-gateway/deployment
image=deployment-$service
health_url=https://closeia.online/api/health

# Un seul déploiement à la fois, tous dépôts confondus.
exec 9>/var/lock/closeia-deploy.lock
flock -w 1200 9 || { echo "Un autre déploiement est toujours en cours." >&2; exit 1; }

stage=$(mktemp -d "$base/.stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
tar --no-same-owner -xzf - -C "$stage"
[ -f "$stage/Dockerfile" ] || { echo "Archive invalide : Dockerfile absent." >&2; exit 1; }

cd "$compose_dir"
compose() { docker compose "$@" </dev/null; }

# Le fichier .env de production n'est jamais dans Git : il n'est ni remplacé ni supprimé.
sync_code() { rsync -a --delete --exclude=/deployment/.env "$1/" "$2/"; }

healthy() {
  local id state code
  for _ in $(seq 60); do
    id=$(compose ps -q "$service" 2>/dev/null || true)
    if [ -n "$id" ]; then
      state=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$id")
      code=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "$health_url" || true)
      case "$state" in healthy|running) [ "$code" = 200 ] && return 0 ;; esac
    fi
    sleep 3
  done
  return 1
}

start() {
  compose up -d --no-build --no-deps "$service"
  if [ "$service" = gateway ]; then
    # nginx ne résout l'adresse de la gateway qu'au chargement de sa configuration.
    compose exec -T frontend nginx -s reload || true
    compose up -d --no-build --no-deps --force-recreate caddy
  fi
}

rollback() {
  trap - ERR
  echo "ÉCHEC : retour à la version précédente de $service." >&2
  compose logs --no-log-prefix --tail=40 "$service" >&2 || true
  sync_code "$backup" "$live"
  if docker image inspect "$image:previous" >/dev/null 2>&1; then
    docker tag "$image:previous" "$image:latest"
    start || true
    healthy && echo "Version précédente rétablie." >&2 || echo "ATTENTION : le site ne répond toujours pas." >&2
  fi
  exit 1
}

mkdir -p "$backup" "$live"
sync_code "$live" "$backup"
if docker image inspect "$image:latest" >/dev/null 2>&1; then docker tag "$image:latest" "$image:previous"; fi

trap rollback ERR
sync_code "$stage" "$live"
compose config --quiet
echo "==> Construction de $service"
compose build "$service"
if [ "$service" = backend ]; then
  echo "==> Migrations de la base"
  compose run --rm --no-deps -T backend npm run migration:run:prod
fi
echo "==> Démarrage de $service"
start
healthy || rollback
trap - ERR
docker image prune -f >/dev/null
echo "==> $repo est en ligne."
