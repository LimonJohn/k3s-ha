# HA k3s cluster on three VMs

[Русская версия](README.ru.md)

Three-node k3s cluster with embedded etcd, provisioned with OpenTofu, configured with Ansible, and running a demo application behind ingress-nginx, MetalLB, cert-manager and Prometheus.

This is a portfolio lab. It is close to a production setup in structure, but it is not a production deployment. The application skeleton and Postman collection are School 21 starter materials; see [NOTICE](NOTICE).

## Architecture

### Infrastructure and management

```mermaid
flowchart TB
    subgraph WS[Workstation]
        direction LR
        C[Debian WSL<br/>Ansible, newman]
        subgraph HV[Ubuntu WSL hypervisor]
            direction TB
            H[libvirt/QEMU<br/>OpenTofu, kubectl, Helm, Docker]
            subgraph NET[libvirt network 192.168.123.0/24]
                K[3 × k3s server nodes<br/>embedded etcd]
            end
        end
    end

    C -->|SSH| H
    C -.->|SSH via ProxyJump| K
    H -->|OpenTofu| K
    H -.->|kubectl / Helm| K
```

The control node and hypervisor are two WSL distributions on the same workstation. The hypervisor hosts the libvirt network and all three cluster VMs; the cluster is not a separate host.

### Request path

External clients and newman reach the application through the optional VPS relay. Ingress exposes only two paths:

```mermaid
flowchart LR
    N[newman / external client] -->|HTTPS| V[VPS relay<br/>optional]
    V -.->|SSH reverse tunnel| I[ingress-nginx]
    I -->|/api/v1/auth| S[session-service]
    I -->|/api/v1/gateway| G[gateway-service]
```

| Ingress path | Backend |
|---|---|
| `/api/v1/auth` | `session-service:8081` |
| `/api/v1/gateway` | `gateway-service:8087` |

The gateway is the API entry point for the rest of the application. Actual downstream calls:

| Caller | Callee | Purpose |
|---|---|---|
| gateway-service | session-service | Token validation and user creation |
| gateway-service | hotel-service | Hotel catalogue |
| gateway-service | booking-service | Bookings and room availability |
| gateway-service | loyalty-service | Loyalty balance |
| gateway-service | report-service | Booking and occupancy reports |
| booking-service | hotel-service | Hotel data and room capacity |
| booking-service | payment-service | Payments and refunds |
| booking-service | loyalty-service | Balance charge |
| booking-service | RabbitMQ | Publishes booking statistics |
| report-service | RabbitMQ | Consumes booking statistics |

| Data store | Used by |
|---|---|
| PostgreSQL | session-service, hotel-service, booking-service, payment-service, loyalty-service, report-service |
| RabbitMQ | booking-service publishes booking statistics; report-service consumes them |

RabbitMQ is used only for asynchronous booking statistics. `booking-service` publishes to the durable fanout exchange `messagequeue-exchange`; `report-service` consumes from the bound queue `messagequeue` and stores the statistics in PostgreSQL.

MetalLB provides the ingress address, and cert-manager provides the TLS certificate.

### Component placement

| Component | Placement |
|---|---|
| Control node | Debian WSL: Ansible, newman |
| Hypervisor | Ubuntu WSL: libvirt/QEMU, OpenTofu, kubectl, Helm, Docker |
| k3s nodes | k3s-1, k3s-2, k3s-3; server + embedded etcd |
| MetalLB, ingress-nginx, cert-manager, kube-prometheus-stack | Cluster-wide |
| Local registry | k3s-1, NodePort 30500 |
| Application | Cluster: 7 Java services, PostgreSQL, RabbitMQ |
| VPS relay | Optional, public access |

The cluster uses three `server` nodes with embedded etcd. Traefik and ServiceLB are disabled: ingress-nginx handles HTTP, MetalLB provides LoadBalancer addresses, and cert-manager issues a wildcard certificate through DNS-01 with acme-dns.

## Stack

| Layer | Components |
|---|---|
| Virtualization | libvirt/QEMU, cloud-init |
| Provisioning | OpenTofu 1.13.9, libvirt provider 0.9.9 |
| Configuration | Ansible |
| Kubernetes | k3s 1.37.2, embedded etcd |
| Load balancer | MetalLB 0.16.2 |
| Ingress | ingress-nginx 4.15.1 |
| TLS | cert-manager 1.21.3, acme-dns, Let's Encrypt |
| Packaging | Kustomize, Helm |
| Registry | registry:2.8.3 |
| Monitoring | kube-prometheus-stack 93.2.2 |
| Application | 7 Java services, PostgreSQL, RabbitMQ |
| Tests | newman/Postman end-to-end integration |

## Results

- Three nodes `Ready`, all with `control-plane,etcd` roles.
- etcd quorum survives the loss of one node.
- MetalLB assigns an external IP in L2 mode.
- ingress-nginx exposes the application.
- cert-manager issues a wildcard TLS certificate.
- Prometheus Operator collects Kubernetes object and node metrics.
- newman: 5 requests, 5 assertions, 0 failures.
- The Postman collection is an end-to-end integration suite: authentication, hotel catalogue, booking and loyalty. It does not cover report endpoints or RabbitMQ statistics directly; payment is exercised through the booking flow.

## Repository layout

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

- `src/ansible` — roles for hypervisor, nodes, k3s, MetalLB, ingress-nginx, cert-manager, registry, monitoring and the application.
- `src/opentofu` — libvirt network, three VMs, cloud-init and inventory output.
- `src/k8s` — Kustomize base and overlay for the application and platform components.
- `src/scripts` — bootstrap, sync, image build, newman, tunnel and relay helpers.
- `src/services` — application skeleton provided by School 21.

## Quick start

The commands assume a Debian/Ubuntu host with libvirt/QEMU, nested virtualization, sudo access and an SSH key pair.

### Prerequisites

- OpenTofu
- Ansible and `uv`
- Docker with BuildKit
- kubectl
- Helm
- newman
- A DNS domain for wildcard TLS (optional for a local-only run)

### Configure

Before the first run, review:

- `src/ansible/group_vars/all.yml` — versions, paths, domain, cluster token;
- `src/opentofu/variables.tf` — hypervisor connection and VM sizing;
- `src/k8s/base/secret.yaml` — database, RabbitMQ and JWT placeholders;
- `src/k8s/infra/cert-manager/acme-dns-secret.example.yaml` — copy to `acme-dns-secret.yaml` only for a real TLS setup.

Every `CHANGE_ME` value must be replaced. The real `acme-dns-secret.yaml` is ignored by Git and is generated by `src/scripts/acme-dns-register.sh`.

### Deploy step by step

```bash
make deps        # working copy of Ansible, uv sync, collections
make hypervisor  # packages, libvirt, Docker, kubectl, Helm, OpenTofu, newman
make infra       # libvirt network, three VMs, inventory
make cluster     # node preparation and HA k3s
make platform    # MetalLB, ingress-nginx, cert-manager, registry, monitoring
make images      # build and push seven application images
make apps        # application manifests and wildcard certificate
make test        # newman integration tests
```

`make hypervisor` asks for the sudo password. The full sequence is also available as:

```bash
make site
```

Public access through a VPS relay is optional:

```bash
make relay   # on the VPS
make tunnel  # on the hypervisor
```

### Verify

```bash
kubectl get nodes -o wide
kubectl get pods -A
kubectl get certificate -n app
make test
```

### Reset

```bash
make reset
```

## What was implemented

- OpenTofu configuration for a libvirt network, three qcow2 VMs, cloud-init and generated Ansible inventory.
- Ansible roles for hypervisor preparation, node preparation, k3s HA, MetalLB, ingress-nginx, cert-manager, local registry, monitoring and application deployment.
- k3s with embedded etcd, three server nodes, Traefik and ServiceLB disabled.
- Kustomize base and `do11` overlay for seven Java services, PostgreSQL, RabbitMQ, ingress and certificate.
- Local Docker registry, image build scripts and containerd registry configuration.
- cert-manager wildcard certificate through DNS-01 and acme-dns.
- kube-prometheus-stack for Kubernetes object and node metrics.
- newman end-to-end integration tests and a detailed build report.

## Problems and solutions

| Problem | Cause | Fix |
|---|---|---|
| Ansible timed out on privilege escalation | Ubuntu 26.04 uses sudo-rs, whose prompt does not match Ansible's expected format | Set `become_exe = /usr/bin/sudo.ws` in `ansible.cfg` |
| Ansible ignored `ansible.cfg` | The repository on `/mnt/d` is world-writable; Ansible refuses such config locations | Keep a working copy on ext4 and sync it with `make ansible-sync` |
| OpenTofu could not download the libvirt provider | Public registry returned 403/404 for `dmacvicar/libvirt` | Use a filesystem mirror for provider 0.9.9 |
| Cloud-init volume produced an inconsistent result | Provider 0.9.9 created an `iso` volume while the configuration expected `raw` | Set `target = { format = { type = "iso" } }` |
| Guest could not see the root filesystem | qcow2 disk was attached with the `raw` driver | Set `driver = { name = "qemu", type = "qcow2" }` |
| VM booted but could not find `root=LABEL=cloudimg-rootfs` | q35 machine type and nested KVM in WSL | Use the `pc` (i440fx) machine type |
| ingress-nginx, PostgreSQL and RabbitMQ failed with permission errors | Ubuntu 26.04 AppArmor profile denied signals between container processes | Disable AppArmor for CRI through a containerd drop-in and restart k3s one node at a time |
| cert-manager did not issue the wildcard certificate | acme-dns secret had the wrong JSON shape and lived in the wrong namespace | Use a `domain -> account` map and place the secret in the cert-manager namespace |
| Maven wrapper failed in Docker builds | rsync removed the executable bit from `mvnw` | Run it as `sh ./mvnw` in the Dockerfile |
| JVM and RabbitMQ pods were killed during startup | Default probes and timeouts were too short for 2 vCPU nodes | Increase startup probe thresholds and readiness timeouts; raise ingress timeouts to 300 seconds |
| Loyalty service returned `NonUniqueResultException` | Repeated test runs created duplicate balance rows | Add a unique index, set `ddl-auto=update` and normalize balances after rollout |

## Screenshots

| | |
|---|---|
| ![Nodes](src/screenshots/01-nodes.png) | ![kube-system](src/screenshots/02-kubesystem.png) |
| ![Ingress service](src/screenshots/03-ingress-svc.png) | ![Certificate](src/screenshots/04-certificate.png) |
| ![Ingress](src/screenshots/05-ingress.png) | ![PV and PVC](src/screenshots/06-pv-pvc.png) |
| ![Application pods](src/screenshots/07-app-pods.png) | ![Monitoring](src/screenshots/08-monitoring.png) |
| ![Virtual machines](src/screenshots/09-vms.png) | ![Application deployment](src/screenshots/10-app-deploy.png) |
| ![newman](src/screenshots/11-newman.png) | |

The screenshots are from the original lab environment. The domain and IP addresses shown there are not configuration requirements.

## Limitations

- Lab environment, not a production deployment.
- Single hypervisor and a local libvirt network.
- Demo database and RabbitMQ credentials are stored in `src/k8s/base/secret.yaml`; replace them before any real use.
- Wildcard TLS requires a domain and an acme-dns account.
- Public access requires a VPS relay and an SSH reverse tunnel.
- The Java application skeleton and Postman collection are School 21 starter materials and are not covered by the MIT license.

## Documentation

Detailed build log with commands, errors and fixes: [`src/REPORT.MD`](src/REPORT.MD) (Russian).

## License

MIT for the original infrastructure code. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
