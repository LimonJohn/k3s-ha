# HA-кластер k3s на трёх виртуальных машинах

[English version](README.md)

Кластер k3s из трёх узлов со встроенным etcd, развёрнутый через OpenTofu, настроенный через Ansible и запускающий демонстрационное приложение, доступное через ingress-nginx, MetalLB, cert-manager и Prometheus.

Это лабораторный проект для портфолио. По структуре он близок к продакшену, но продакшен-развёртыванием не является. Каркас приложения и коллекция Postman — стартовые материалы Школы 21; см. [NOTICE](NOTICE).

## Архитектура

### Инфраструктура и управление

```mermaid
flowchart TB
    subgraph WS[Workstation]
        direction LR
        C[Debian WSL<br/>Ansible, newman]
        subgraph HV[Ubuntu WSL, гипервизор]
            direction TB
            H[libvirt/QEMU<br/>OpenTofu, kubectl, Helm, Docker]
            subgraph NET[сеть libvirt 192.168.123.0/24]
                K[3 × k3s server-узла<br/>встроенный etcd]
            end
        end
    end

    C -->|SSH| H
    C -.->|SSH через ProxyJump| K
    H -->|OpenTofu| K
    H -.->|kubectl / Helm| K
```

Control node и гипервизор — два WSL-дистрибутива на одной рабочей машине. Гипервизор содержит сеть libvirt и все три VM кластера; кластер не является отдельным хостом.

### Путь запроса

Внешние клиенты и newman попадают в приложение через необязательный VPS-релей. Ingress открывает только два пути:

```mermaid
flowchart LR
    N[newman / внешний клиент] -->|HTTPS| V[VPS-релей<br/>необязательно]
    V -.->|Обратный SSH-туннель| I[ingress-nginx]
    I -->|/api/v1/auth| S[session-service]
    I -->|/api/v1/gateway| G[gateway-service]
```

| Путь ingress | Backend |
|---|---|
| `/api/v1/auth` | `session-service:8081` |
| `/api/v1/gateway` | `gateway-service:8087` |

Gateway — точка входа в API для остального приложения. Реальные вызовы между сервисами:

| Вызывающий | Вызываемый | Назначение |
|---|---|---|
| gateway-service | session-service | Проверка токена и создание пользователя |
| gateway-service | hotel-service | Каталог отелей |
| gateway-service | booking-service | Бронирования и доступность номеров |
| gateway-service | loyalty-service | Баланс программы лояльности |
| gateway-service | report-service | Отчёты по бронированиям и загрузке |
| booking-service | hotel-service | Данные об отелях и вместимости |
| booking-service | payment-service | Платежи и возвраты |
| booking-service | loyalty-service | Списание баланса |
| booking-service | RabbitMQ | Публикация статистики бронирований |
| report-service | RabbitMQ | Получение статистики бронирований |

| Хранилище | Кем используется |
|---|---|
| PostgreSQL | session-service, hotel-service, booking-service, payment-service, loyalty-service, report-service |
| RabbitMQ | booking-service публикует статистику бронирований; report-service её получает |

RabbitMQ используется только для асинхронной передачи статистики бронирований. `booking-service` публикует сообщения в durable fanout exchange `messagequeue-exchange`, `report-service` читает их из очереди `messagequeue` и сохраняет статистику в PostgreSQL.

MetalLB выдаёт адрес ingress, cert-manager — TLS-сертификат.

### Размещение компонентов

| Компонент | Где работает |
|---|---|
| Control node | Debian WSL: Ansible, newman |
| Гипервизор | Ubuntu WSL: libvirt/QEMU, OpenTofu, kubectl, Helm, Docker |
| Узлы k3s | k3s-1, k3s-2, k3s-3; server + встроенный etcd |
| MetalLB, ingress-nginx, cert-manager, kube-prometheus-stack | В масштабе кластера |
| Локальный registry | k3s-1, NodePort 30500 |
| Приложение | Кластер: 7 Java-сервисов, PostgreSQL, RabbitMQ |
| VPS-релей | Необязательно, публичный доступ |

Кластер состоит из трёх узлов `server` со встроенным etcd. Traefik и ServiceLB отключены: HTTP-трафик обслуживает ingress-nginx, MetalLB предоставляет адреса типа LoadBalancer, а cert-manager выпускает wildcard-сертификат по DNS-01 через acme-dns.

## Стек

| Уровень | Компоненты |
|---|---|
| Виртуализация | libvirt/QEMU, cloud-init |
| Подготовка инфраструктуры | OpenTofu 1.13.9, libvirt provider 0.9.9 |
| Конфигурация | Ansible |
| Kubernetes | k3s 1.37.2, встроенный etcd |
| Балансировщик нагрузки | MetalLB 0.16.2 |
| Ingress | ingress-nginx 4.15.1 |
| TLS | cert-manager 1.21.3, acme-dns, Let's Encrypt |
| Упаковка манифестов | Kustomize, Helm |
| Реестр образов | registry:2.8.3 |
| Мониторинг | kube-prometheus-stack 93.2.2 |
| Приложение | 7 Java-сервисов, PostgreSQL, RabbitMQ |
| Тесты | newman/Postman, e2e-интеграция |

## Результаты

- Три узла `Ready`, все с ролями `control-plane,etcd`.
- Кворум etcd сохраняется при потере одного узла.
- MetalLB назначает внешний IP в режиме L2.
- Приложение доступно через ingress-nginx.
- cert-manager выпускает wildcard-сертификат TLS.
- Prometheus Operator собирает метрики объектов Kubernetes и узлов.
- newman: 5 запросов, 5 проверок, 0 ошибок.
- Коллекция Postman — набор end-to-end интеграционных тестов: аутентификация, каталог отелей, бронирование и программа лояльности. Отчёты и статистику RabbitMQ она напрямую не проверяет; payment участвует в сценарии бронирования.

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

- `src/ansible` — роли для гипервизора, узлов, k3s, MetalLB, ingress-nginx, cert-manager, реестра образов, мониторинга и приложения.
- `src/opentofu` — сеть libvirt, три VM, cloud-init и генерация inventory для Ansible.
- `src/k8s` — базовый слой и overlay Kustomize для приложения и платформенных компонентов.
- `src/scripts` — скрипты начальной настройки, синхронизации, сборки образов, newman, туннеля и релея.
- `src/services` — каркас приложения, предоставленный Школой 21.

## Быстрый старт

Команды рассчитаны на хост Debian/Ubuntu с libvirt/QEMU, вложенной виртуализацией, доступом sudo и парой SSH-ключей.

### Требования

- OpenTofu
- Ansible и `uv`
- Docker с BuildKit
- kubectl
- Helm
- newman
- Домен DNS для wildcard TLS (необязательно для локального запуска)

### Настройка

Перед первым запуском проверьте:

- `src/ansible/group_vars/all.yml` — версии, пути, домен, токен кластера;
- `src/opentofu/variables.tf` — подключение к гипервизору и размеры VM;
- `src/k8s/base/secret.yaml` — заготовки для базы, RabbitMQ и JWT;
- `src/k8s/infra/cert-manager/acme-dns-secret.example.yaml` — скопировать в `acme-dns-secret.yaml` только для реальной настройки TLS.

Каждое значение `CHANGE_ME` нужно заменить. Реальный `acme-dns-secret.yaml` не попадает в Git и генерируется скриптом `src/scripts/acme-dns-register.sh`.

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

`make hypervisor` спрашивает пароль sudo. Всю последовательность можно запустить одной командой:

```bash
make site
```

Публичный доступ через VPS-релей нужен только при необходимости:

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

- Конфигурация OpenTofu: сеть libvirt, три qcow2-VM, cloud-init и генерация inventory для Ansible.
- Роли Ansible для гипервизора, узлов, HA k3s, MetalLB, ingress-nginx, cert-manager, локального реестра образов, мониторинга и развёртывания приложения.
- k3s со встроенным etcd на трёх узлах `server`; Traefik и ServiceLB отключены.
- Базовый слой и overlay `do11` Kustomize для семи Java-сервисов, PostgreSQL, RabbitMQ, ingress и сертификата.
- Локальный реестр образов Docker, скрипты сборки и настройка containerd для работы с ним.
- Выпуск wildcard-сертификата в cert-manager по DNS-01 через acme-dns.
- kube-prometheus-stack для метрик объектов Kubernetes и узлов.
- Интеграционные e2e-тесты newman и подробный отчёт о сборке.

## Проблемы и решения

| Проблема | Причина | Решение |
|---|---|---|
| Ansible падал с таймаутом при повышении привилегий | В Ubuntu 26.04 используется sudo-rs, чей формат запроса пароля не совпадает с тем, что ожидает Ansible | Указать `become_exe = /usr/bin/sudo.ws` в `ansible.cfg` |
| Ansible игнорировал `ansible.cfg` | Каталог `/mnt/d` доступен на запись всем пользователям, а Ansible не читает конфигурацию из таких мест | Держать рабочую копию на ext4 и синхронизировать её через `make ansible-sync` |
| OpenTofu не мог скачать провайдер libvirt | Публичный registry возвращал 403/404 для `dmacvicar/libvirt` | Подключить filesystem mirror для провайдера 0.9.9 |
| Cloud-init volume вызывал inconsistent result | Провайдер 0.9.9 создавал volume в формате `iso`, хотя в конфигурации был указан `raw` | Указать `target = { format = { type = "iso" } }` |
| Гостевая система не видела корневую файловую систему | Диск qcow2 подключался с драйвером `raw` | Указать `driver = { name = "qemu", type = "qcow2" }` |
| VM загружалась, но не находила `root=LABEL=cloudimg-rootfs` | Тип машины q35 и вложенный KVM в WSL | Использовать тип машины `pc` (i440fx) |
| ingress-nginx, PostgreSQL и RabbitMQ падали из-за ошибок прав | Профиль AppArmor в Ubuntu 26.04 запрещал сигналы между процессами контейнера | Отключить AppArmor для CRI через drop-in containerd и перезапускать k3s по одному узлу |
| cert-manager не выпускал wildcard-сертификат | У secret для acme-dns была неверная JSON-структура, и он лежал не в том namespace | Использовать map `domain -> account` и положить secret в namespace cert-manager |
| Maven wrapper падал при сборке Docker-образа | rsync снимал бит выполнения с `mvnw` | Запускать его как `sh ./mvnw` в Dockerfile |
| Поды JVM и RabbitMQ перезапускались при старте | Стандартные пробы и таймауты были слишком короткими для узлов с 2 vCPU | Увеличить пороги startup probe и таймауты readiness, поднять таймауты ingress до 300 секунд |
| Сервис лояльности возвращал `NonUniqueResultException` | Повторные тестовые прогоны создавали дубли строк баланса | Добавить уникальный индекс, включить `ddl-auto=update` и нормализовать балансы после rollout |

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

- Это лабораторная среда, а не продакшен-развёртывание.
- Один гипервизор и локальная сеть libvirt.
- Демонстрационные учётные данные базы и RabbitMQ лежат в `src/k8s/base/secret.yaml`; перед реальным использованием их нужно заменить.
- Для wildcard TLS нужны домен и аккаунт acme-dns.
- Для публичного доступа нужны VPS-релей и обратный SSH-туннель.
- Каркас Java-приложения и коллекция Postman — стартовые материалы Школы 21; лицензия MIT на них не распространяется.

## Документация

Подробный журнал сборки с командами, ошибками и исправлениями: [`src/REPORT.MD`](src/REPORT.MD) (русский).

## Лицензия

MIT распространяется на оригинальный инфраструктурный код. См. [LICENSE](LICENSE) и [NOTICE](NOTICE).
