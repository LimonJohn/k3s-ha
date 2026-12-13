# HA-кластер k3s на трёх виртуальных машинах

[English version](README.md)

Кластер k3s из трёх узлов со встроенным etcd, развёрнутый через OpenTofu, настроенный через Ansible и запускающий демонстрационное приложение за ingress-nginx, MetalLB, cert-manager и Prometheus.

Это портфолио-лаборатория. По структуре она близка к продакшену, но не является продакшен-развёртыванием. Каркас приложения и коллекция Postman — стартовые материалы Школы 21; см. [NOTICE](NOTICE).

## Архитектура

```mermaid
flowchart TD
    A[Control node<br/>Ansible, kubectl, newman] --> B[Hypervisor<br/>libvirt, OpenTofu]
    B --> C[k3s-1<br/>server + etcd]
    B --> D[k3s-2<br/>server + etcd]
    B --> E[k3s-3<br/>server + etcd]
    C --> F[MetalLB]
    F --> G[ingress-nginx]
    G --> H[Demo application<br/>7 Java services + PostgreSQL + RabbitMQ]
    C --> I[cert-manager<br/>wildcard TLS]
    C --> J[Local registry]
    C --> K[kube-prometheus-stack]
```

Кластер использует три узла `server` со встроенным etcd. Traefik и ServiceLB отключены: ingress-nginx обрабатывает HTTP, MetalLB выдаёт адреса LoadBalancer, cert-manager выпускает wildcard-сертификат через DNS-01 с acme-dns.

## Стек

| Уровень | Компоненты |
|---|---|
| Виртуализация | libvirt/QEMU, cloud-init |
| Подготовка инфраструктуры | OpenTofu 1.13.9, libvirt provider 0.9.9 |
| Конфигурация | Ansible |
| Kubernetes | k3s 1.37.2, встроенный etcd |
| Балансировщик | MetalLB 0.16.2 |
| Ingress | ingress-nginx 4.15.1 |
| TLS | cert-manager 1.21.3, acme-dns, Let's Encrypt |
| Упаковка | Kustomize, Helm |
| Registry | registry:2 |
| Мониторинг | kube-prometheus-stack 93.2.2 |
| Приложение | 7 Java-сервисов, PostgreSQL, RabbitMQ |
| Тесты | newman/Postman, e2e-интеграция |

## Результаты

- Три узла `Ready`, все с ролями `control-plane,etcd`.
- Кворум etcd переживает потерю одного узла.
- MetalLB выдаёт внешний IP в режиме L2.
- ingress-nginx публикует приложение.
- cert-manager выпускает wildcard TLS-сертификат.
- Prometheus Operator собирает метрики кластера и приложения.
- newman: 5 запросов, 5 проверок, 0 ошибок.
- Коллекция Postman — это end-to-end интеграционный набор: аутентификация, каталог отелей, бронирование и лояльность.

## Структура репозитория

```text
.
├── Makefile
├── LICENSE
├── NOTICE
└── src
    ├── ansible
    ├── k8s
    ├── opentofu
    ├── scripts
    ├── services
    ├── application_tests.postman_collection.json
    ├── screenshots
    └── REPORT.MD
```

- `src/ansible` — роли для гипервизора, узлов, k3s, MetalLB, ingress-nginx, cert-manager, registry, мониторинга и приложения.
- `src/opentofu` — сеть libvirt, три VM, cloud-init и вывод inventory.
- `src/k8s` — base и overlay Kustomize для приложения и платформенных компонентов.
- `src/scripts` — скрипты bootstrap, sync, сборки образов, newman, туннеля и релея.
- `src/services` — каркас приложения, предоставленный Школой 21.

## Быстрый старт

Команды предполагают хост Debian/Ubuntu с libvirt/QEMU, вложенной виртуализацией, доступом sudo и парой SSH-ключей.

### Требования

- OpenTofu
- Ansible и `uv`
- Docker с BuildKit
- kubectl
- Helm
- newman
- Домен DNS для wildcard TLS (необязательно для локального запуска)

### Настройка

Перед первым запуском проверить:

- `src/ansible/group_vars/all.yml` — версии, пути, домен, токен кластера;
- `src/opentofu/variables.tf` — подключение к гипервизору и размеры VM;
- `src/k8s/base/secret.yaml` — заготовки для базы, RabbitMQ и JWT;
- `src/k8s/infra/cert-manager/acme-dns-secret.example.yaml` — копировать в `acme-dns-secret.yaml` только для реальной настройки TLS.

Каждое значение `CHANGE_ME` нужно заменить. Реальный `acme-dns-secret.yaml` игнорируется Git и генерируется скриптом `src/scripts/acme-dns-register.sh`.

### Развёртывание по шагам

```bash
make deps        # рабочая копия Ansible, uv sync, коллекции
make hypervisor  # пакеты, libvirt, Docker, kubectl, Helm, OpenTofu, newman
make infra       # сеть libvirt, три VM, inventory
make cluster     # подготовка узлов и HA k3s
make platform    # MetalLB, ingress-nginx, cert-manager, registry, мониторинг
make images      # сборка и push семи образов приложения
make apps        # манифесты приложения и wildcard-сертификат
make test        # интеграционные тесты newman
```

`make hypervisor` спрашивает пароль sudo. Полная последовательность также доступна как:

```bash
make site
```

Публичный доступ через VPS-релей необязателен:

```bash
make relay   # на VPS
make tunnel  # на гипервизоре
```

### Проверка

```bash
kubectl get nodes -o wide
kubectl get pods -A
kubectl get certificate -n app
make test
```

### Сброс

```bash
make reset
```

## Что реализовано

- Конфигурация OpenTofu для сети libvirt, трёх qcow2 VM, cloud-init и сгенерированного Ansible inventory.
- Роли Ansible для подготовки гипервизора, подготовки узлов, HA k3s, MetalLB, ingress-nginx, cert-manager, локального registry, мониторинга и развёртывания приложения.
- k3s со встроенным etcd, три узла server, Traefik и ServiceLB отключены.
- Base и overlay `do11` Kustomize для семи Java-сервисов, PostgreSQL, RabbitMQ, ingress и сертификата.
- Локальный Docker registry, скрипты сборки образов и конфигурация registry для containerd.
- Wildcard-сертификат cert-manager через DNS-01 и acme-dns.
- kube-prometheus-stack для метрик кластера и приложения.
- Интеграционные e2e-тесты newman и подробный отчёт о сборке.

## Проблемы и решения

| Проблема | Причина | Решение |
|---|---|---|
| Ansible падал по таймауту на повышении привилегий | В Ubuntu 26.04 используется sudo-rs, чей prompt не совпадает с ожидаемым форматом Ansible | Указать `become_exe = /usr/bin/sudo.ws` в `ansible.cfg` |
| Ansible игнорировал `ansible.cfg` | Репозиторий на `/mnt/d` доступен на запись всем; Ansible не читает конфигурацию из такого места | Держать рабочую копию на ext4 и синхронизировать её через `make ansible-sync` |
| OpenTofu не мог скачать libvirt provider | Публичный registry возвращал 403/404 для `dmacvicar/libvirt` | Использовать filesystem mirror для provider 0.9.9 |
| Cloud-init volume давал inconsistent result | Provider 0.9.9 создавал volume в формате `iso`, хотя в конфигурации был указан `raw` | Указать `target = { format = { type = "iso" } }` |
| Гость не видел корневую файловую систему | Диск qcow2 подключался с драйвером `raw` | Указать `driver = { name = "qemu", type = "qcow2" }` |
| VM загружалась, но не находила `root=LABEL=cloudimg-rootfs` | Тип машины q35 и вложенный KVM в WSL | Использовать тип машины `pc` (i440fx) |
| ingress-nginx, PostgreSQL и RabbitMQ падали с ошибками прав | Профиль AppArmor в Ubuntu 26.04 запрещал сигналы между процессами контейнера | Отключить AppArmor для CRI через drop-in containerd и перезапускать k3s по одному узлу |
| cert-manager не выпускал wildcard-сертификат | У acme-dns secret была неверная JSON-структура, и он лежал не в том namespace | Использовать map `domain -> account` и положить secret в namespace cert-manager |
| Maven wrapper падал в Docker-сборке | rsync снимал executable-бит с `mvnw` | Запускать его как `sh ./mvnw` в Dockerfile |
| Поды JVM и RabbitMQ убивались при старте | Стандартные пробы и таймауты были слишком короткими для узлов с 2 vCPU | Увеличить пороги startup probe и таймауты readiness; поднять таймауты ingress до 300 секунд |
| Loyalty service возвращал `NonUniqueResultException` | Повторные тестовые прогоны создавали дубли строк баланса | Добавить уникальный индекс, включить `ddl-auto=update` и нормализовать балансы после rollout |

## Скриншоты

| | |
|---|---|
| ![Узлы](src/screenshots/01-nodes.png) | ![kube-system](src/screenshots/02-kubesystem.png) |
| ![Ingress service](src/screenshots/03-ingress-svc.png) | ![Сертификат](src/screenshots/04-certificate.png) |
| ![Ingress](src/screenshots/05-ingress.png) | ![PV и PVC](src/screenshots/06-pv-pvc.png) |
| ![Поды приложения](src/screenshots/07-app-pods.png) | ![Мониторинг](src/screenshots/08-monitoring.png) |
| ![Виртуальные машины](src/screenshots/09-vms.png) | ![Развёртывание приложения](src/screenshots/10-app-deploy.png) |
| ![newman](src/screenshots/11-newman.png) | |

Скриншоты сделаны в исходной лабораторной среде. Домен и IP-адреса на них не являются требованиями к конфигурации.

## Ограничения

- Лабораторная среда, не продакшен-развёртывание.
- Один гипервизор и локальная сеть libvirt.
- Демонстрационные учётные данные базы и RabbitMQ лежат в `src/k8s/base/secret.yaml`; перед реальным использованием их нужно заменить.
- Wildcard TLS требует домен и аккаунт acme-dns.
- Публичный доступ требует VPS-релей и обратный SSH-туннель.
- Каркас Java-приложения и коллекция Postman — стартовые материалы Школы 21, они не покрыты лицензией MIT.

## Документация

Подробный журнал сборки с командами, ошибками и исправлениями: [`src/REPORT.MD`](src/REPORT.MD) (русский).

## Лицензия

MIT для оригинального инфраструктурного кода. См. [LICENSE](LICENSE) и [NOTICE](NOTICE).
