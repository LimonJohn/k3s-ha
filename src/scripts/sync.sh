#!/usr/bin/env bash
# Синхронизация репозитория на гипервизор. Запуск с Debian: make sync
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
hypervisor=${HYPERVISOR:-do11-hypervisor}
remote_root=${DO11_ROOT:-/home/nekou/DO11}
key=${DO11_KEY:-$HOME/.ssh/do11/do11}

# shellcheck disable=SC2029  # переменные раскрываются на клиенте
if ! ssh "$hypervisor" "test -w '$remote_root'"; then
  echo "Нет прав на $remote_root на гипервизоре." >&2
  echo "Исправь один раз: ssh -t $hypervisor 'sudo chown -R \$USER:\$USER $remote_root'" >&2
  exit 1
fi

# shellcheck disable=SC2029
ssh "$hypervisor" "mkdir -p '$remote_root/src' '$remote_root/keys' && chmod 700 '$remote_root/keys'"

rsync -az --delete --chmod=D755,F644 \
  --exclude '.terraform/' \
  --exclude '*.tfstate' \
  --exclude '*.tfstate.*' \
  --exclude 'inventory.yml' \
  --exclude '.venv/' \
  "$repo_root/src/" "$hypervisor:$remote_root/src/"

# shellcheck disable=SC2029
ssh "$hypervisor" "chmod 755 '$remote_root'/src/scripts/*.sh"
scp -q "$key.pub" "$hypervisor:$remote_root/keys/do11.pub"

echo "synced $repo_root/src -> $hypervisor:$remote_root/src"
