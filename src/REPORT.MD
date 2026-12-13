## Отчёт по проекту DO11_AdvK8s
Выполнил: LimonJohn

## Содержание

- [Part 1. Развёртывание собственного кластера k3s](#part-1-развёртывание-собственного-кластера-k3s)
- [Полезные команды (Part 1)](#полезные-команды-part-1)
- [Полезные команды (любая часть)](#полезные-команды-любая-часть)

## Part 1. Развёртывание собственного кластера k3s

Кластер собран на **k3s** с встроенным etcd (три server-узла), без внешней базы etcd и без
kubeadm. Все действия автоматизированы Ansible, OpenTofu, Helm и kustomize; ручных шагов
осталось минимум.

Итог:

- 3 узла k3s в режиме `server`, все `control-plane,etcd`, статус `Ready`;
- MetalLB в L2-режиме, ingress-nginx с адресом `192.168.123.240`;
- cert-manager выпустил wildcard-сертификат `*.realmi.jumpingcrab.com`;
- PostgreSQL и RabbitMQ работают с persistent volume;
- Prometheus Operator собирает метрики;
- приложение доступно по `https://do11.realmi.jumpingcrab.com:8443`;
- newman: 5 запросов, 5 assertions, 0 ошибок.

### Подготовка окружения

Топология:

```
Windows + WSL
├── Debian WSL            — управляющий терминал: Ansible, newman, make
└── Ubuntu 26.04 WSL      — гипервизор: libvirt/QEMU, OpenTofu, kubectl, helm, Docker
    └── libvirt network do11 192.168.123.0/24
        ├── k3s-1  192.168.123.11  2 vCPU / 3 GiB / 20 GiB
        ├── k3s-2  192.168.123.12  2 vCPU / 3 GiB / 20 GiB
        └── k3s-3  192.168.123.13  2 vCPU / 3 GiB / 20 GiB
```

Разделение ролей:

| Роль | Дистрибутив | Что установлено |
|---|---|---|
| Control node | Debian 13 (WSL, `neko`) | `uv`, `ansible-core` 2.20.1 (+ `ansible-lint`, `yamllint`), `git`, `newman`; рабочая копия Ansible на ext4 |
| Гипервизор | Ubuntu 26.04 (WSL, `nekou`) | libvirt/QEMU, OpenTofu, kubectl, helm, Docker, newman; SSH на `127.0.0.1:2223` по ключу |
| Кластер | 3 × Ubuntu 26.04 VM | k3s `v1.37.2+k3s1`, встроенный etcd |

Дистрибутивы WSL делят network namespace, поэтому sshd гипервизора слушает `127.0.0.1:2223`
(22 занят sshd Debian). С control node гипервизор доступен как alias `do11-hypervisor`
(`~/.ssh/do11/do11`); VPS — как alias `vpn`.

DNS:

| Запись | Значение |
|---|---|
| `do11.realmi.jumpingcrab.com` | `A 62.60.231.170` |
| `_acme-challenge.realmi.jumpingcrab.com` | `CNAME 766470ac-d7d5-4db2-b348-8a357930642e.auth.acme-dns.io` |

Версии:

| Компонент | Версия |
|---|---|
| Ubuntu | 26.04.1 LTS, kernel 7.0.0-43-generic |
| k3s | v1.37.2+k3s1 |
| kubectl | v1.37.2 |
| Helm | v3.22.1 |
| OpenTofu | 1.13.9 |
| provider libvirt | 0.9.9 |
| ingress-nginx | 4.15.1 (controller 1.15.1) |
| cert-manager | v1.21.3 |
| MetalLB | 0.16.2 |
| kube-prometheus-stack | 93.2.2 |
| newman | 6.2.1 |
| Docker | 29.1.3 |

#### sudo-rs и `--ask-become-pass`

В Ubuntu 26.04 по умолчанию стоит **sudo-rs** — переписанный на Rust sudo, у которого
другой формат prompt'а. Ansible в `check_password_prompt()` ждёт строку, начинающуюся с
`[sudo via ansible, key=...] password:`, а sudo-rs оборачивает её в `[sudo: ...]`, поэтому
`Gathering Facts` падает с `Timeout (12s) waiting for privilege escalation prompt` даже при
верном пароле.

Лечится указанием классического бинаря в `ansible.cfg` (проверено: `/usr/bin/sudo.ws` есть в Ubuntu 26.04):

```ini
[privilege_escalation]
become_exe = /usr/bin/sudo.ws
```

Play `hypervisor` (роль `hypervisor` в `provisioning.yaml`) запускается с `--ask-become-pass`,
потому что пользователь `nekou` на гипервизоре требует пароль. На узлах k3s пользователь
`ansible` создан cloud-init с правилом `sudo: "ALL=(ALL) NOPASSWD:ALL"`, поэтому роли `node`
и `k3s` работают без пароля.

#### Ansible и `/mnt/d`

Ansible не читает `ansible.cfg` из world-writable каталога (`/mnt/d` смонтирован как drvfs с
правами 777). Поэтому рабочая копия держится на ext4: `make ansible-sync` копирует
`src/ansible` в `~/DO11/ansible`, и все playbook запускаются оттуда.

Работа разбита на роли (`src/ansible/roles`): `hypervisor`, `node`, `k3s`, `metallb`,
`ingress_nginx`, `cert_manager`, `registry`, `monitoring`, `apps`. Playbook'и:
`provisioning.yaml` (полный порядок), `validation.yaml`, `reset.yaml`, `upgrade.yaml`.

#### OpenTofu и provider libvirt

Публичные registry OpenTofu отдавали 403/404 для provider `dmacvicar/libvirt`. Provider 0.9.9
положен в файловый mirror:

```
~/DO11/.local/share/opentofu/plugins/registry.opentofu.org/dmacvicar/libvirt/0.9.9/linux_amd64
```

`~/.tofurc`:

```hcl
provider_installation {
  filesystem_mirror {
    path = "/home/nekou/DO11/.local/share/opentofu/plugins"
  }
  direct {
    exclude = ["registry.opentofu.org/dmacvicar/libvirt"]
  }
}
```

Это позволяет `tofu init` работать без обращения к registry.

### 1. Получить набор виртуальных машин для кластера.

OpenTofu создаёт:

- libvirt network `do11`, NAT, `192.168.123.0/24`, шлюз `192.168.123.1`;
- base volume из Ubuntu 26.04 cloud image;
- три qcow2-overlay диска по 20 GiB с backing store;
- три cloud-init ISO с `user-data`, `meta-data`, `network-config`;
- три домена `k3s-1..3` с MAC-адресами `52:54:00:11:22:31..33`.

Cloud-init создаёт пользователя `ansible`, ставит SSH-ключ и настраивает статическую сеть через
netplan. IP-адреса не выдаются DHCP:

```
k3s-1  192.168.123.11/24
k3s-2  192.168.123.12/24
k3s-3  192.168.123.13/24
gateway 192.168.123.1
DNS 1.1.1.1, 8.8.8.8
```

Создание:

```bash
make infra
```

Проверка:

```bash
virsh list --all
virsh domifaddr k3s-1
ping -c1 192.168.123.11
```

Три VM запущены:

![virsh list --all](screenshots/09-vms.png)

#### Особенности provider 0.9.9

При первом apply выявлены две проблемы provider:

1. Cloud-init volume создаётся провайдером с форматом `iso`, хотя в конфигурации был указан
   `raw`. Провайдер возвращал `Provider produced inconsistent result after apply`. Исправлено:
   в `cloudinit.tf` явно указан `target = { format = { type = "iso" } }`.
2. Для qcow2-диска провайдер по умолчанию ставил driver `raw`, из-за чего гость не видел
   корневую файловую систему. В `domains.tf` добавлен driver:

```hcl
driver = { name = "qemu", type = "qcow2" }
```

#### Машина q35 и вложенный KVM

С `type_machine = "q35"` в гостях появлялись ошибки:

```
virtio-pci: Unable to change power state from D3cold to D0, device inaccessible
```

Ядро загружалось, но не находило `root=LABEL=cloudimg-rootfs`. Причина — особенности
вложенного KVM в WSL. Решение: машина `pc` (i440fx). После этого все три VM загрузились и
получили сеть.

### 2. Установить k3s на всех трёх машинах без стандартного Ingress Controller (`--disable=traefik`).

Первый сервер:

```text
server
--cluster-init
--disable=traefik,servicelb
--node-ip=192.168.123.11
--advertise-address=192.168.123.11
--write-kubeconfig-mode=644
--token=<token>
```

`traefik` отключён, потому что ingress-nginx ставится отдельно. `servicelb` отключён, потому
что роль LoadBalancer выполняет MetalLB.

Перед установкой роль `node` (`roles/node/tasks/main.yaml`) готовит узлы:

- ждёт SSH и завершения cloud-init;
- отключает swap и убирает его из `/etc/fstab`;
- загружает `overlay` и `br_netfilter`;
- настраивает sysctl для Kubernetes;
- ставит `curl`, `ca-certificates`, `jq`, `socat`, `conntrack`;
- создаёт `/srv/postgres` и `/srv/registry` на k3s-1.

Установка:

```bash
make cluster
```

Проверка — три узла `Ready`, роли `control-plane,etcd`:

![kubectl get nodes](screenshots/01-nodes.png)

В `kube-system` нет Traefik (`--disable=traefik`):

![kubectl get pods -n kube-system](screenshots/02-kubesystem.png)

#### AppArmor и сигналы внутри контейнеров

Ubuntu 26.04 загружает профиль `cri-containerd.apparmor.d`. В нём запрещена операция `signal`
между процессами контейнера. Симптомы:

- ingress-nginx не мог сделать reload: `kill(16, 1) failed (13: Permission denied)`;
- PostgreSQL не мог сделать checkpoint: `could not signal for checkpoint: Permission denied`;
- RabbitMQ и другие процессы падали по liveness.

Решение — отключить AppArmor для CRI через штатный drop-in containerd. Роль `k3s` создаёт файл:

```
/var/lib/rancher/k3s/agent/etc/containerd/config-v3.toml.d/99-do11-apparmor.toml
```

```toml
[plugins.'io.containerd.cri.v1.runtime']
  disable_apparmor = true
```

и перезапускает k3s по одному узлу (`serial: 1`), чтобы не потерять кворум etcd. После этого
новые контейнеры запускаются как `unconfined`. Для ingress-nginx дополнительно оставлен
`appArmorProfile: Unconfined` в values — страховка для reload nginx.

### 3. Выполнить подключение узлов через `k3s server --token`/`--server`.

Остальные два узла подключаются к первому серверу:

```text
server
--server=https://192.168.123.11:6443
--token=<token>
--node-ip=192.168.123.12|13
--disable=traefik,servicelb
```

Токен первого сервера:

```bash
sudo cat /var/lib/rancher/k3s/server/node-token
```

Ansible читает его из переменной и передаёт в `--token` (флаг `no_log: true`). `--server`
указывает на API первого сервера, `--node-ip` фиксирует адрес узла в общей сети.

Выбрана схема **3 server HA с embedded etcd**: формулировка задания «`k3s server` с `--token` и
`--server` для рабочих узлов и мастера» буквально означает дополнительный control-plane, а не
`k3s agent`. Обязательное условие — `--cluster-init` на первом сервере, иначе будет SQLite и HA
не соберётся.

Kubeconfig забирается с k3s-1, адрес API заменяется с `127.0.0.1` на `192.168.123.11` и
кладётся на гипервизор в `~/.kube/config` (режим 600). Отдельный `--tls-san` не нужен: k3s
автоматически включает IP ноды в serving-сертификат.

### 4. Установить Ingress Controller Nginx вместо стандартного.

До ingress-nginx ставится **MetalLB** (пул адресов для `Service type: LoadBalancer`), затем
сам контроллер. Оба — Helm-чарты.

MetalLB, чарт 0.16.2, L2-режим:

```yaml
addresses:
  - 192.168.123.240-192.168.123.250
```

`L2Advertisement do11-l2`, без BGP. ingress-nginx получает `192.168.123.240`.

На 2 vCPU стандартные пробы MetalLB с `timeoutSeconds: 1` не успевали: это приводило к
перезапускам speaker/controller и зацикливанию memberlist. В `values.yaml` увеличены
`failureThreshold`, `periodSeconds` и `timeoutSeconds`; после этого controller и три speaker
стабильны.

ingress-nginx, чарт 4.15.1, `service.type: LoadBalancer`, один replica. В values:

- `use-forwarded-headers: "true"`;
- `proxy-body-size: "16m"`;
- `proxy-read-timeout`, `proxy-send-timeout` — 300 секунд;
- `appArmorProfile: Unconfined`.

Таймауты нужны потому, что POST бронирования на 61 день последовательно ходит в
payment-service: холодный прогон занимает около 67 секунд, повторный — около 29. Со
стандартными 60 секундами ingress отдавал 504, хотя backend продолжал работу.

Установка:

```bash
make platform
```

Service `ingress-nginx-controller` получает `192.168.123.240` от MetalLB:

![kubectl get svc,deploy -n ingress-nginx](screenshots/03-ingress-svc.png)

### 5. Получить доменное имя и настроить cert-manager с wildcard-сертификатом.

cert-manager v1.21.3. ClusterIssuer `letsencrypt-prod` использует **DNS-01** через `acme-dns`
(wildcard нельзя выпустить по HTTP-01):

```yaml
solvers:
  - dns01:
      acmeDNS:
        host: https://auth.acme-dns.io
        accountSecretRef:
          name: acme-dns-credentials
          key: acme-dns.json
```

В FreeDNS добавляется одна CNAME-запись `_acme-challenge.realmi.jumpingcrab.com` → `fulldomain`
acme-dns; Let's Encrypt идёт по ней и проверяет TXT. Домен остаётся на FreeDNS.

Certificate:

```yaml
dnsNames:
  - "*.realmi.jumpingcrab.com"
secretName: wildcard-realmi-tls
issuerRef:
  name: letsencrypt-prod
  kind: ClusterIssuer
```

Результат:

```text
NAME              READY   SECRET                ISSUER             STATUS
wildcard-realmi   True    wildcard-realmi-tls   letsencrypt-prod   Certificate is up to date
```

Certificate `Ready=True`:

![kubectl get certificate -n app](screenshots/04-certificate.png)

#### Особенности acme-dns

Две ошибки, которые пришлось исправить:

- Secret содержал account-объект, а cert-manager ждёт **map `domain -> account`**:

```json
{
  "realmi.jumpingcrab.com": {
    "username": "...",
    "password": "...",
    "fulldomain": "...auth.acme-dns.io",
    "subdomain": "...",
    "allowfrom": []
  }
}
```

- Secret лежал в namespace `app`, а `ClusterIssuer` читает `accountSecretRef` из cluster resource
  namespace, то есть из `cert-manager`.

После исправления формата и namespace сертификат выпустился. Файл `acme-dns-secret.yaml`
генерирует `src/scripts/acme-dns-register.sh` и он не коммитится.

### 6. Создать ресурс Ingress для своего домена.

```yaml
host: do11.realmi.jumpingcrab.com
tls:
  secretName: wildcard-realmi-tls
paths:
  /api/v1/auth    -> session-service:8081
  /api/v1/gateway -> gateway-service:8087
```

Ingress использует `ingressClassName: nginx` и TLS-секрет wildcard-сертификата от
cert-manager. Корневого пути `/` нет — приложение это REST API, его маршруты живут под
`/api/v1/auth` и `/api/v1/gateway`.

![kubectl get ingress -n app](screenshots/05-ingress.png)

### 7. Создать PV для PostgreSQL.

Явный PV обязателен по заданию. PostgreSQL работает на `StatefulSet` с локальным PV
`postgres-pv` (`local.path: /srv/postgres`, `nodeAffinity` на k3s-1,
`storageClassName: manual`, 1 GiB):

![kubectl get pv,pvc](screenshots/06-pv-pvc.png)

Каталог `/srv/postgres` создаёт роль `node` с `owner: 70`, `group: 70`, `mode: 0700`: local PV не
делает chown, а postgres в alpine работает под UID 70. RabbitMQ использует
`volumeClaimTemplates` и storageClass `local-path`; registry — отдельный PV `registry-pv` 5 GiB.

### 8. Запустить приложение из DO10.

Приложение взято из DO10: 7 Java-сервисов, PostgreSQL, RabbitMQ. Манифесты лежат в
`src/k8s/base`, overlay `src/k8s/overlays/do11`. Сервисы: session, hotel, booking, payment,
loyalty, report, gateway.

Образы собираются из `src/services/*/Dockerfile` и пушатся в локальный registry
`192.168.123.11:30500/<service>:do11`:

```bash
make images
```

Проверка registry:

```json
{"repositories":["booking-service","gateway-service","hotel-service",
"loyalty-service","payment-service","report-service","session-service"]}
```

Деплой:

```bash
make apps
```

Все поды приложения `Running`:

![kubectl get pods -n app](screenshots/07-app-pods.png)

![kubectl get deploy -n app](screenshots/10-app-deploy.png)

#### Локальный registry

Registry работает в кластере на k3s-1: Deployment `registry:2`, Service `NodePort 30500`,
PV `registry-pv`, PVC `registry-data`, путь `/srv/registry`. Docker на гипервизоре доверяет
insecure registry (`/etc/docker/daemon.json`), k3s containerd настроен на тот же endpoint через
`/etc/rancher/k3s/registries.yaml`.

#### Сборка образов

- Docker BuildKit обязателен из-за `RUN --mount=type=cache`;
- пакет `docker-buildx` добавлен в пакеты гипервизора;
- `mvnw` после rsync теряет executable-бит, поэтому в Dockerfile используется `sh ./mvnw`.

#### Пробы и таймауты

На 2 vCPU:

- JVM-сервисы стартовали 60–100 секунд, стандартный startup probe убивал их через 60. Увеличены
  `failureThreshold` (до 60) и `periodSeconds` (до 5);
- RabbitMQ `rabbitmq-diagnostics` не укладывался в 10 секунд — таймауты проб увеличены,
  CPU limit поднят до 1;
- ingress-nginx отдавал 504 на бронировании — `proxy-read-timeout` и `proxy-send-timeout`
  увеличены до 300 секунд.

### 9. Запустить функциональные тесты Postman.

Приложение опубликовано публично (см. раздел «Публичный доступ»), поэтому newman запускается с
control node напрямую:

```bash
make test
```

Финальный прогон:

```text
→ Login User
  GET https://do11.realmi.jumpingcrab.com:8443/api/v1/auth/authorize [200 OK, 888ms]
  ✓ Login as a regular user

→ Get Hotles
  GET https://do11.realmi.jumpingcrab.com:8443/api/v1/gateway/hotels [200 OK, 715ms]
  ✓ Get hotels info

→ Get Hotel
  GET https://do11.realmi.jumpingcrab.com:8443/api/v1/gateway/hotels/... [200 OK, 586ms]
  ✓ Get hotels info

→ Book Hotel
  POST https://do11.realmi.jumpingcrab.com:8443/api/v1/gateway/booking [201 Created, 55.9s]
  ✓ Book hotel

→ Get User's Loyalty Balance
  GET https://do11.realmi.jumpingcrab.com:8443/api/v1/gateway/loyalty [200 OK, 623ms]
  ✓ Get user's loyalty balance

requests: 5, assertions: 5, failed: 0
```

![newman](screenshots/11-newman.png)

`Book Hotel` долгий (28–67 секунд в зависимости от прогрева JVM), потому что в теле запроса
интервал с 2022-10-18 по 2022-12-18: сервис последовательно создаёт бронь на каждый день, ходит
в loyalty и payment. Поэтому ingress-nginx настроен на 300 секунд — всё укладывается в таймаут.

#### Повторные тесты

Повторный newman на той же базе создаёт дополнительные брони и накопленный баланс — это
ожидаемо и тесту не мешает. Если база загрязнена параллельными/оборванными запросами, в
`balances_db` могли появиться две строки на одного `user_uid`, и чтение падало с
`NonUniqueResultException`. Код сервиса не менялся, исправление инфраструктурное: удалена
дублирующая строка `balances`, создан уникальный индекс `balances_user_uid_key`, в Deployment
loyalty добавлен `SPRING_JPA_HIBERNATE_DDL_AUTO=update`, а роль `apps` после rollout
нормализует `balances` (удаляет дубли и создаёт индекс, если его нет).

### 10. Установить и запустить Prometheus Operator.

`kube-prometheus-stack` 93.2.2 в namespace `monitoring`. Работают Prometheus, Operator,
kube-state-metrics и node-exporter на каждом узле.

Проверка:

![kubectl get pods -n monitoring](screenshots/08-monitoring.png)

### Публичный доступ (VPS-релей)

Домашние порты 80/443/2223 с VPS закрыты, публичного IPv6 у дома нет, поэтому выбран обратный
SSH-туннель с гипервизора на VPS.

На VPS порт 443 занят, поэтому приложение опубликовано на **8443**. Установлен
`libnginx-mod-stream`, конфиг `/etc/nginx/stream.d/do11.conf`:

```nginx
# DO11 relay: nginx stream -> SSH reverse tunnel
# 8443 — публичный TCP, 9443 — локальный конец ssh -R.
stream {
    server {
        listen 8443;
        proxy_pass 127.0.0.1:9443;
        proxy_timeout 1h;
    }
}
```

В `/etc/nginx/nginx.conf` добавлен `include /etc/nginx/stream.d/*.conf;`. Firewall:
`ufw allow 8443/tcp comment 'DO11 relay'`. TLS на VPS не завершается — байты идут в ingress-nginx
как есть, сертификат остаётся в кластере.

На гипервизоре создан отдельный ключ `~/.ssh/do11-tunnel`, на VPS в `authorized_keys` добавлена
ограниченная запись:

```text
no-pty,no-agent-forwarding,no-X11-forwarding,permitlisten="127.0.0.1:9443" ssh-ed25519 AAAA... do11-tunnel
```

Установлен user-сервис systemd `~/.config/systemd/user/do11-tunnel.service`:

```ini
[Unit]
Description=DO11 reverse tunnel to VPS
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/bin/ssh -NT \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=30 \
  -o ServerAliveCountMax=3 \
  -o BatchMode=yes \
  -i /home/nekou/.ssh/do11-tunnel \
  -R 127.0.0.1:9443:192.168.123.240:443 \
  -p 40178 vpsadmin@62.60.231.170
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
```

Включён linger, чтобы сервис работал без активной SSH-сессии:

```bash
loginctl enable-linger nekou
systemctl --user enable --now do11-tunnel.service
```

Проверка:

```bash
ss -ltn | grep 9443          # на VPS
curl -I https://do11.realmi.jumpingcrab.com:8443/
```

### Воспроизведение с нуля

```bash
# 1. Управляющий узел
make deps

# 2. Гипервизор (нужен пароль sudo)
make hypervisor

# 3. VM, сеть, inventory
make infra

# 4. Подготовка узлов и k3s
make cluster

# 5. Платформа
make platform

# 6. Образы приложения
make images

# 7. Приложение и wildcard-сертификат
make apps

# 8. Проверка кластера
make verify

# 9. Публикация
make relay
make tunnel

# 10. Функциональные тесты
make test
```

Для чистого стенда:

```bash
cd src/opentofu
tofu destroy
```

Затем повторить `make infra`.

### Полезные команды (Part 1)

```bash
# Состояние узлов и подов
kubectl get nodes -o wide
kubectl get pods --all-namespaces

# Токен k3s и журнал сервиса
sudo cat /var/lib/rancher/k3s/server/node-token
sudo journalctl -u k3s -n 30

# Wildcard-сертификат
kubectl get certificate -n app
kubectl describe certificate wildcard-realmi -n app

# Ingress и сервисы
kubectl get ingress -n app
kubectl get svc --all-namespaces

# Поды приложения и их логи
kubectl get pods -n app
kubectl logs deploy/gateway-service -n app

# Prometheus Operator
kubectl get pods -n monitoring
```

### Рассмотренные альтернативы

- **CAPI + CAPO** — отклонено: CAPO требует OpenStack (у нас libvirt), CAPI bootstrap использует
  kubeadm (а задание требует k3s), объём YAML и сложность выше.
- **axivo/k3s-cluster** — отклонено: Cilium и Gateway API вместо ingress-nginx, Longhorn вместо
  local PV, VictoriaMetrics вместо Prometheus Operator, рассчитан на более крупные узлы и тянет нерелевантные роли (Raspberry Pi, USB trim, postfix).
- **Striveworks/terraform-provider-k3s** — отклонено как основной путь: провайдер в active
  development, прячет `k3s server --token/--server` внутрь ресурса, token и ключи попадают в OpenTofu state, отладка сложнее.
- **Проброс портов на домашнем роутере** — не использован: домашние 80/443 закрыты со стороны VPS, IPv4 динамический, IPv6 нет. VPS-релей работает независимо от провайдера.

### Ограничения

- Приложение опубликовано на нестандартном порту 8443: 443 на VPS занят.
- Реальный IP клиента не доходит до ingress: туннель и MetalLB видят гипервизор. Для newman и
  проверки функциональности это не важно.
- Гипервизор — WSL. После перезагрузки Windows нужно запустить WSL, после чего systemd поднимет
  user-сервис туннеля (linger включён).
- PostgreSQL PV локальный, не реплицируется; под привязан к k3s-1 через `nodeAffinity`. Это
  соответствует требованию локального PV, но не даёт отказоустойчивости данных при потере узла.
- Registry также локальный, на k3s-1.
- k3s token хранится в `group_vars/all.yml` в открытом виде. Для production нужен ansible-vault
  или внешний secret store.
- 3 × 2 vCPU — тесный стенд для семи JVM, Prometheus и MetalLB; поэтому пробы и таймауты
  подобраны с запасом.
- Внешний участок домашний ISP ↔ VPS периодически теряет SYN-пакеты. Это проявляется как
  `connect ETIMEDOUT` в newman; скрипт `newman.sh` повторяет прогон до трёх раз только при
  сетевых ошибках, ошибки приложения не маскируются.

## Полезные команды (любая часть)

### WSL / окружение

```bash
# Список дистрибутивов WSL и их состояние
wsl.exe -l -v

# Вход на гипервизор
ssh do11-hypervisor

# Версии инструментов на гипервизоре
kubectl version --client
helm version
tofu version
```

### k3s / kubectl

```bash
# Текущий контекст и узлы
kubectl config current-context
kubectl get nodes

# Все поды кластера
kubectl get pods --all-namespaces

# События кластера
kubectl get events --all-namespaces

# Разбор проблемы пода
kubectl describe pod <pod> -n <namespace>
kubectl logs <pod> -n <namespace>

# Порт-форвард до сервиса без ingress
kubectl port-forward svc/gateway-service 8087:8087 -n app
```

### Helm

```bash
# Установленные релизы
helm list --all-namespaces

# Значения релиза
helm get values <release> -n <namespace>

# Обновить или поставить релиз
helm upgrade --install <release> <chart> -n <namespace> -f values.yaml
```

### OpenTofu

```bash
# План и состояние
tofu plan
tofu output

# Пересоздать кластер с нуля
tofu destroy
```

### Ansible

```bash
# Синтаксис-проверка playbook
uv run ansible-playbook provisioning.yaml --syntax-check

# Запуск по тегам
uv run ansible-playbook provisioning.yaml --tags k3s

# Снос кластера в обратном порядке
uv run ansible-playbook reset.yaml
```

### Registry и образы

```bash
# Каталог образов в локальном registry
curl http://192.168.123.11:30500/v2/_catalog

# Собрать и запушить все образы
make images
```

### Публикация

```bash
# Статус обратного туннеля
systemctl --user status do11-tunnel

# Публичный URL (порт 8443)
curl -I https://do11.realmi.jumpingcrab.com:8443/api/v1/gateway/hotels
```
