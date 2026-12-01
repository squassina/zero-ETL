#!/usr/bin/env bash
# One-shot setup: .env, local LLM (GPU if /dev/dri exists, else CPU), Postgres + ClickHouse loads, PuppyGraph + schema. Safe to re-run. Linux only (/dev/dri, getent).
set -euo pipefail
cd "$(dirname "$0")"

command -v docker >/dev/null || { echo "docker not found: install Docker Engine with the compose plugin" >&2; exit 1; }

gid() { getent group "$1" | cut -d: -f3 || true; }

wait_healthy() { # $1 = service, $2 = hint printed while waiting
  echo "Waiting for $1 ($2). Follow with: docker compose logs -f $1"
  until [ "$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q "$1")")" = healthy ]; do
    [ "$(docker inspect -f '{{.State.Status}}' "$(docker compose ps -q "$1")")" = running ] \
      || { echo "$1 stopped. See: docker compose logs $1" >&2; exit 1; }
    printf .; sleep 10
  done
  echo " ready"
}

if [ ! -f .env ]; then
  echo "1/4 Creating .env"
  cp .env.example .env
  key=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
  sed -i \
    -e "s/^PUPPYGRAPH_SECURITY_KEY=.*/PUPPYGRAPH_SECURITY_KEY=$key/" \
    -e "s/^RENDER_GID=.*/RENDER_GID=$(gid render | grep . || echo 0)/" \
    -e "s/^VIDEO_GID=.*/VIDEO_GID=$(gid video | grep . || echo 0)/" .env
else
  echo "1/4 Using existing .env"
  # Add keys introduced since this .env was created (e.g. CLICKHOUSE_PASSWORD), with their example values.
  while IFS= read -r line; do
    case "$line" in [A-Z]*=*) grep -q "^${line%%=*}=" .env || { echo "$line" >> .env; echo "  added ${line%%=*} to .env"; } ;; esac
  done < .env.example
fi

# Checked on every run; COMPOSE_FILE in .env makes plain `docker compose` commands follow the same choice.
sed -i '/^COMPOSE_FILE=/d' .env
if compgen -G '/dev/dri/renderD*' >/dev/null; then
  echo "GPU found (/dev/dri): Vulkan llama.cpp with Qwen3-14B"
  model="Qwen3-14B, ~9 GB"
else
  echo "No GPU found: CPU llama.cpp with Qwen3-4B (slower answers)"
  echo "COMPOSE_FILE=docker-compose.yml:docker-compose.cpu.yml" >> .env
  model="Qwen3-4B, ~2.5 GB"
fi

echo "2/4 Starting llama.cpp and loading the model"
docker compose up -d llama
wait_healthy llama "first run downloads $model"

echo "3/4 Starting Postgres, ClickHouse and PuppyGraph"
echo "    First run downloads ~670 MB into ./data, loads ~1M sales into Postgres (~1 min) and 5.7M companies into ClickHouse (~30 s)."
docker compose up -d
wait_healthy postgres "sales"
wait_healthy clickhouse "companies"

echo "4/4 Uploading the graph schema"
until [ "$(docker inspect -f '{{.State.Status}}' "$(docker compose ps -aq schema-init)")" = exited ]; do sleep 5; done
[ "$(docker inspect -f '{{.State.ExitCode}}' "$(docker compose ps -aq schema-init)")" = 0 ] \
  || { echo "Schema upload failed. See: docker compose logs schema-init" >&2; exit 1; }

cat <<'EOF'

Ready.
  PuppyGraph UI + AI: http://localhost:8081  (user puppygraph, password in .env)
  llama.cpp:          http://localhost:8080
  Postgres:           localhost:5432  (db/user ppd, password in .env)
  ClickHouse:         http://localhost:8123  (db companies, user ch, password in .env)
  Dashboard queries:  dashboards.md
EOF
