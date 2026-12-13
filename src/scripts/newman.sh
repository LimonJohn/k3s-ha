#!/usr/bin/env bash
# Функциональные тесты Postman. Запуск с Debian: make test
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
collection="$repo_root/src/application_tests.postman_collection.json"
api_host=${API_HOST:-https://do11.realmi.jumpingcrab.com}
users_port=${USERS_PORT:-8443}
gateway_port=${GATEWAY_PORT:-8443}
metallb_ip=${METALLB_IP:-192.168.123.240}

code=000
for _ in {1..15}; do
  code=$(curl -sS --max-time 10 -o /dev/null -w '%{http_code}' \
    "$api_host:$gateway_port/api/v1/gateway/hotels" 2>/dev/null || true)
  [[ "$code" =~ ^[234][0-9][0-9]$ ]] && break
  sleep 2
done

if [[ ! "$code" =~ ^[234][0-9][0-9]$ ]]; then
  echo "Публичный адрес $api_host:$gateway_port недоступен (HTTP ${code:-000})." >&2
  echo "Проверь VPS-релей и туннель: make relay, make tunnel." >&2
  echo "Локальный резерв: API_HOST=https://$metallb_ip USERS_PORT=443 GATEWAY_PORT=443 make test" >&2
  exit 1
fi

run_newman() {
  newman run "$collection" \
    --env-var API_HOST="$api_host" \
    --env-var USERS_PORT="$users_port" \
    --env-var GATEWAY_PORT="$gateway_port"
}

# Внешний участок до VPS периодически теряет SYN. Повторяем только
# сетевые ошибки, не ошибки приложения. Бронь идемпотентна по балансу
# за счёт уникального индекса loyalty.
for attempt in 1 2 3; do
  output=$(mktemp)
  if run_newman 2>&1 | tee "$output"; then
    rm -f "$output"
    exit 0
  fi
  if ! grep -qE 'ETIMEDOUT|ECONNRESET|ENOTFOUND|socket hang up|connect ' "$output"; then
    rm -f "$output"
    exit 1
  fi
  echo "Сетевая ошибка на попытке ${attempt}/3, повтор..." >&2
  rm -f "$output"
  sleep 5
done
exit 1
