#!/usr/bin/env bash
# Регистрация acme-dns и генерация Secret для cert-manager.
# Запуск с Debian: src/scripts/acme-dns-register.sh
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
out="$repo_root/src/k8s/infra/cert-manager/acme-dns-secret.yaml"

domain=${ACME_DOMAIN:-realmi.jumpingcrab.com}
response=$(curl -fsS -X POST https://auth.acme-dns.io/register)

python3 - "$response" "$out" "$domain" <<'PY'
import json
import sys

payload = json.loads(sys.argv[1])
out = sys.argv[2]
domain = sys.argv[3]

secret = {
    "apiVersion": "v1",
    "kind": "Secret",
    "metadata": {
        "name": "acme-dns-credentials",
        "namespace": "cert-manager",
    },
    "type": "Opaque",
    "stringData": {
        # cert-manager ждёт map[domain]Account, а не сам Account.
        "acme-dns.json": json.dumps({domain: payload}, separators=(",", ":")),
    },
}

with open(out, "w", encoding="utf-8") as handle:
    handle.write("# Сгенерировано acme-dns-register.sh, не коммитить.\n")
    handle.write(json.dumps(secret, indent=2, ensure_ascii=False))
    handle.write("\n")

print("secret:", out)
print(f"CNAME _acme-challenge.{domain} ->", payload["fulldomain"])
PY

chmod 600 "$out"
