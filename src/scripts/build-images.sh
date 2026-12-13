#!/usr/bin/env bash
# Сборка и push семи образов в локальный registry. Запуск на гипервизоре: make images
set -euo pipefail

repo_root=${DO11_ROOT:-/home/nekou/DO11}/src
registry=${REGISTRY:-192.168.123.11:30500}
tag=${TAG:-do11}

export DOCKER_BUILDKIT=1

docker_run() {
  if docker info >/dev/null 2>&1; then
    docker "$@"
  else
    # Группа docker применена, но текущая SSH-сессия её ещё не видит.
    sg docker -c "docker $(printf '%q ' "$@")"
  fi
}

for dir in "$repo_root"/services/*/; do
  service=$(basename "$dir")
  [[ -f "$dir/Dockerfile" ]] || continue
  image="$registry/$service:$tag"
  echo "==> build $image"
  docker_run build --tag "$image" "$dir"
  echo "==> push $image"
  docker_run push "$image"
done

echo "==> registry catalog"
curl -fsS "http://$registry/v2/_catalog"
echo
