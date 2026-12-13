#!/usr/bin/env bash
# Публикация DO11 через VPS: nginx stream :8443 -> обратный SSH-туннель :9443.
# Запуск с Debian: make relay
# На VPS: sudo bash vps-relay.sh
#
# TLS не terminates на VPS: байты уходят в ingress-nginx как есть,
# сертификат *.realmi.jumpingcrab.com остаётся в кластере.
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  exec sudo -- "$0" "$@"
fi

listen_port=${RELAY_PORT:-8443}
tunnel_port=${TUNNEL_PORT:-9443}
conf=/etc/nginx/stream.d/do11.conf
nginx_conf=/etc/nginx/nginx.conf
marker="# DO11 relay: nginx stream -> SSH reverse tunnel"

echo "== Установка libnginx-mod-stream"
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq libnginx-mod-stream

echo "== Конфиг stream ${listen_port} -> 127.0.0.1:${tunnel_port}"
install -d -m 0755 /etc/nginx/stream.d
cat >"$conf" <<EOF
${marker}
# ${listen_port} — публичный TCP, ${tunnel_port} — локальный конец ssh -R.
stream {
    server {
        listen ${listen_port};
        proxy_pass 127.0.0.1:${tunnel_port};
        proxy_timeout 1h;
    }
}
EOF

if ! grep -qF "$marker" "$nginx_conf"; then
  echo "== Добавление include в ${nginx_conf}"
  cp -a "$nginx_conf" "${nginx_conf}.do11.bak"
  printf '\n%s\ninclude /etc/nginx/stream.d/*.conf;\n' "$marker" >>"$nginx_conf"
fi

echo "== Проверка конфигурации nginx"
nginx -t
systemctl reload nginx

echo "== Firewall"
ufw allow "${listen_port}/tcp" comment 'DO11 relay' >/dev/null
ufw status | grep -E "^(Status|${listen_port}/tcp)" || true

echo
echo "Готово. Проверка:"
printf '  ss -ltn | grep %q\n' ":${listen_port}\\b"
printf '  ss -ltn | grep %q\n' ":${tunnel_port}\\b"
