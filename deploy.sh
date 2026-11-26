#!/usr/bin/env bash
# Deploy (or upgrade) CVAT on a Linux VM with HTTPS, public sign-up disabled,
# and an admin account.
#
# Usage, from this folder on the VM:
#   cp .env.example .env    # then edit .env
#   ./deploy.sh
#
# Safe to run again: it only clones CVAT if missing, `docker compose up`
# only recreates changed containers, and the admin is only created once.
# To upgrade, change CVAT_VERSION in .env and run it again.
set -euo pipefail

DEPLOY_DIR="$(cd "$(dirname "$0")" && pwd)"
CVAT_DIR="$DEPLOY_DIR/cvat"
ENV_FILE="$DEPLOY_DIR/.env"

die() { echo "error: $*" >&2; exit 1; }

[ -f "$ENV_FILE" ] || die "$ENV_FILE not found. Copy .env.example to .env and fill it in."
! grep -q $'\r' "$ENV_FILE" || die "$ENV_FILE has Windows line endings; fix with: sed -i 's/\r\$//' .env"
# Read KEY=value lines literally (no shell expansion), so passwords may
# contain $, quotes or spaces.
while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in '' | '#'*) continue ;; esac
    export "${line%%=*}=${line#*=}"
done <"$ENV_FILE"

for var in CVAT_VERSION CVAT_HOST ACME_EMAIL CVAT_ADMIN_USERNAME CVAT_ADMIN_EMAIL CVAT_ADMIN_PASSWORD; do
    [ -n "${!var:-}" ] || die "$var is empty in $ENV_FILE"
done
[ "$CVAT_VERSION" != "dev" ] || die "CVAT_VERSION must be a release tag such as v2.74.0, not dev"
[ "${#CVAT_ADMIN_PASSWORD}" -ge 12 ] || die "CVAT_ADMIN_PASSWORD must be at least 12 characters"

command -v docker >/dev/null || die "Docker is not installed (see https://docs.docker.com/engine/install/)"
docker compose version >/dev/null 2>&1 || die "the Docker Compose plugin is not installed"
command -v git >/dev/null || die "git is not installed"

# 1. Get the CVAT compose files at exactly the release being deployed, so the
#    compose files always match the image versions.
if [ ! -d "$CVAT_DIR/.git" ]; then
    echo "Cloning CVAT $CVAT_VERSION..."
    git clone --quiet --depth 1 --branch "$CVAT_VERSION" https://github.com/cvat-ai/cvat.git "$CVAT_DIR"
else
    current="$(git -C "$CVAT_DIR" describe --tags --exact-match 2>/dev/null || echo unknown)"
    if [ "$current" != "$CVAT_VERSION" ]; then
        echo "Switching CVAT files from $current to $CVAT_VERSION..."
        git -C "$CVAT_DIR" fetch --quiet --depth 1 origin "refs/tags/$CVAT_VERSION:refs/tags/$CVAT_VERSION"
        git -C "$CVAT_DIR" checkout --quiet "$CVAT_VERSION"
    fi
fi

compose() {
    docker compose \
        --project-directory "$CVAT_DIR" \
        --env-file "$ENV_FILE" \
        -f "$CVAT_DIR/docker-compose.yml" \
        -f "$CVAT_DIR/docker-compose.https.yml" \
        -f "$DEPLOY_DIR/docker-compose.no-signup.yml" \
        "$@"
}

# 2. Start (or update) all containers.
echo "Starting CVAT..."
compose pull --quiet
compose up -d

# 3. Create the admin account once the server has finished its database
#    migrations. The password is passed through the environment, never on a
#    command line. post_save signals put a superuser in CVAT's "admin" role.
echo "Waiting for the CVAT server, then checking the admin account..."
create_admin() {
    docker exec -i \
        -e CVAT_ADMIN_USERNAME -e CVAT_ADMIN_EMAIL -e CVAT_ADMIN_PASSWORD \
        cvat_server python3 manage.py shell 2>/dev/null <<'PY'
import os
from django.contrib.auth import get_user_model

User = get_user_model()
username = os.environ["CVAT_ADMIN_USERNAME"]
if User.objects.filter(username=username).exists():
    print(f"RESULT: admin account '{username}' already exists, left unchanged")
else:
    User.objects.create_superuser(
        username, os.environ["CVAT_ADMIN_EMAIL"], os.environ["CVAT_ADMIN_PASSWORD"]
    )
    print(f"RESULT: created admin account '{username}'")
PY
}

for attempt in $(seq 1 60); do
    if output="$(create_admin)" && grep -q '^RESULT:' <<<"$output"; then
        grep '^RESULT:' <<<"$output" | sed 's/^RESULT: //'
        break
    fi
    [ "$attempt" -lt 60 ] || die "the CVAT server did not become ready in 10 minutes; check: docker logs cvat_server"
    sleep 10
done

cat <<EOF

CVAT is running at https://$CVAT_HOST
  - Log in with the admin account '$CVAT_ADMIN_USERNAME'.
  - Create labeller accounts at https://$CVAT_HOST/admin (Users > Add user).
  - Public sign-up is disabled.
The HTTPS certificate can take a minute to be issued on the first start.
EOF
