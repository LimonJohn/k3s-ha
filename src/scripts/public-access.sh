#!/usr/bin/env bash
# Публикация приложения: Windows portproxy + socat до MetalLB.
# Запуск на гипервизоре: ssh -t do11-hypervisor 'sudo bash ~/DO11/src/scripts/public-access.sh'
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  exec sudo -- "$0" "$@"
fi

metallb_ip=${METALLB_IP:-192.168.123.240}
wsl_ip=$(ip -4 route get 1.1.1.1 | awk '{for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit }}')
netsh=/mnt/c/Windows/System32/netsh.exe
powershell=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe

if [[ -z "$wsl_ip" ]]; then
  echo "Не удалось определить IP WSL" >&2
  exit 1
fi

echo "WSL IP: $wsl_ip"
echo "MetalLB: $metallb_ip"

for port in 80 443; do
  "$netsh" interface portproxy delete v4tov4 listenport="$port" listenaddress=0.0.0.0 >/dev/null 2>&1 || true
  "$netsh" interface portproxy add v4tov4 \
    listenport="$port" listenaddress=0.0.0.0 \
    connectport="$port" connectaddress="$wsl_ip"
done

"$powershell" -NoProfile -Command "
  foreach (\$p in 80,443) {
    \$name = \"DO11 TCP \$p\"
    if (-not (Get-NetFirewallRule -DisplayName \$name -ErrorAction SilentlyContinue)) {
      New-NetFirewallRule -DisplayName \$name -Direction Inbound -Action Allow -Protocol TCP -LocalPort \$p | Out-Null
    }
  }
"

for port in 80 443; do
  unit="/etc/systemd/system/do11-socat-${port}.service"
  cat >"$unit" <<EOF
[Unit]
Description=DO11 socat ${port} to MetalLB
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/socat TCP-LISTEN:${port},fork,reuseaddr TCP:${metallb_ip}:${port}
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable --now "do11-socat-${port}.service"
done

echo
echo "Windows portproxy:"
"$netsh" interface portproxy show all
echo
echo "Проверка изнутри гипервизора:"
curl -fsS -o /dev/null -w '%{http_code}\n' \
  --resolve do11.realmi.jumpingcrab.com:443:"$metallb_ip" \
  https://do11.realmi.jumpingcrab.com/api/v1/gateway/hotels || true
echo
echo "Осталось на роутере: пробросить TCP 80 и 443 на Windows-хост."
