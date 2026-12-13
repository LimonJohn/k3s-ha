#!/usr/bin/env bash
# Одноразовая настройка SSH на WSL-гипервизоре. Запуск: sudo bash bootstrap-hypervisor.sh <pubkey>
set -euo pipefail

if [[ ${EUID} -ne 0 ]]; then
  echo "Запусти через sudo" >&2
  exit 1
fi

user=${SUDO_USER:-nekou}
key_file=${1:-/home/$user/DO11/keys/do11.pub}
port=2223

if [[ ! -f "$key_file" ]]; then
  echo "Нет публичного ключа: $key_file" >&2
  exit 1
fi

apt-get update
apt-get install -y openssh-server

install -d -m 700 -o "$user" -g "$user" "/home/$user/.ssh"
touch "/home/$user/.ssh/authorized_keys"
chown "$user:$user" "/home/$user/.ssh/authorized_keys"
chmod 600 "/home/$user/.ssh/authorized_keys"
grep -qF "$(cat "$key_file")" "/home/$user/.ssh/authorized_keys" || \
  cat "$key_file" >>"/home/$user/.ssh/authorized_keys"

cat >/etc/ssh/sshd_config.d/99-do11.conf <<EOF
Port ${port}
PubkeyAuthentication yes
PasswordAuthentication no
PermitRootLogin no
EOF

sshd -t

# Ubuntu 26.04 использует socket activation: без daemon-reload генератор
# оставит старый порт в /run/systemd/generator/ssh.socket.d/addresses.conf.
systemctl daemon-reload
systemctl enable ssh
systemctl restart ssh.socket
systemctl restart ssh

ss -ltnp | grep ":${port}" || true
echo "sshd слушает ${port}, пользователь ${user}, только pubkey"
