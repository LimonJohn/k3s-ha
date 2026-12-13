#!/usr/bin/env bash
# Обратный SSH-туннель с гипервизора на VPS.
# Запуск с Debian: make tunnel
#
# По умолчанию ставит user-сервис systemd (без sudo): на WSL достаточно
# loginctl enable-linger. TUNNEL_SCOPE=system ставит системный unit.
set -euo pipefail

hypervisor=${HYPERVISOR:-do11-hypervisor}
vps=${VPS_HOST:-vpn}
vps_user=${VPS_USER:-vpsadmin}
vps_port=${VPS_PORT:-40178}
vps_addr=${VPS_ADDR:-62.60.231.170}
tunnel_port=${TUNNEL_PORT:-9443}
metallb_ip=${METALLB_IP:-192.168.123.240}
target_port=${TARGET_PORT:-443}
scope=${TUNNEL_SCOPE:-user}

hv_user=$(ssh "$hypervisor" 'id -un')
hv_key="/home/${hv_user}/.ssh/do11-tunnel"

echo "== Ключ ${hv_key}"
# shellcheck disable=SC2029  # раскрытие переменных на клиенте — намеренно
ssh "$hypervisor" "test -f '${hv_key}' || ssh-keygen -q -t ed25519 -N '' -C do11-tunnel -f '${hv_key}'"
# shellcheck disable=SC2029
pub=$(ssh "$hypervisor" "cat '${hv_key}.pub'")

echo "== Ограниченная запись в authorized_keys на ${vps}"
line="no-pty,no-agent-forwarding,no-X11-forwarding,permitlisten=\"127.0.0.1:${tunnel_port}\" ${pub}"
ssh "$vps" 'mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys'
ssh "$vps" "sed -i '/do11-tunnel/d' ~/.ssh/authorized_keys"
printf '%s\n' "$line" | ssh "$vps" 'cat >> ~/.ssh/authorized_keys'

echo "== known_hosts на гипервизоре"
# shellcheck disable=SC2029
ssh "$hypervisor" "ssh-keygen -F '[${vps_addr}]:${vps_port}' >/dev/null 2>&1 || ssh-keyscan -p ${vps_port} ${vps_addr} >> ~/.ssh/known_hosts"

unit_body=$(cat <<EOF
[Unit]
Description=DO11 reverse tunnel to VPS
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/ssh -NT \\
  -o ExitOnForwardFailure=yes \\
  -o ServerAliveInterval=30 \\
  -o ServerAliveCountMax=3 \\
  -o BatchMode=yes \\
  -i ${hv_key} \\
  -R 127.0.0.1:${tunnel_port}:${metallb_ip}:${target_port} \\
  -p ${vps_port} ${vps_user}@${vps_addr}
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
EOF
)

# Убираем временный ssh -fNT и осиротевший sshd-session на VPS,
# иначе удалённый порт 9443 занят и ssh -R падает.
# shellcheck disable=SC2029
ssh "$hypervisor" "pkill -f '[s]sh -fNT.*:${tunnel_port}' 2>/dev/null || true"
# shellcheck disable=SC2029
ssh "$vps" "sudo -n fuser -k ${tunnel_port}/tcp >/dev/null 2>&1 || true"

if [[ "$scope" == "system" ]]; then
  unit=/etc/systemd/system/do11-tunnel.service
  unit_tmp=/tmp/do11-tunnel.service
  # shellcheck disable=SC2029
  printf '%s\n' "$unit_body" | sed "/^WantedBy=/c\\WantedBy=multi-user.target" |
    ssh "$hypervisor" "cat > '${unit_tmp}'"
  # shellcheck disable=SC2029
  ssh -t "$hypervisor" "sudo install -m 0644 '${unit_tmp}' '${unit}' && rm -f '${unit_tmp}' && sudo systemctl daemon-reload && sudo systemctl enable do11-tunnel.service && sudo systemctl restart do11-tunnel.service"
else
  unit="/home/${hv_user}/.config/systemd/user/do11-tunnel.service"
  # shellcheck disable=SC2029
  ssh "$hypervisor" "mkdir -p '$(dirname "${unit}")'"
  # shellcheck disable=SC2029
  printf '%s\n' "$unit_body" | ssh "$hypervisor" "cat > '${unit}'"
  # shellcheck disable=SC2029
  ssh "$hypervisor" "loginctl enable-linger '${hv_user}' >/dev/null 2>&1 || true; systemctl --user daemon-reload; systemctl --user enable do11-tunnel.service; systemctl --user restart do11-tunnel.service"
fi

echo "== Проверка"
# shellcheck disable=SC2029
ssh "$hypervisor" "systemctl --user --no-pager --lines=0 status do11-tunnel.service 2>/dev/null | head -5 || systemctl --no-pager --lines=0 status do11-tunnel.service | head -5"
# shellcheck disable=SC2029
ssh "$vps" "ss -ltn | grep ':${tunnel_port}\\b' || { echo 'Порт туннеля не слушается' >&2; exit 1; }"

echo
echo "Готово: VPS :8443 -> 127.0.0.1:${tunnel_port} -> ${metallb_ip}:${target_port}"
