SHELL := /bin/bash
HYPERVISOR ?= do11-hypervisor
REMOTE_ROOT ?= /home/nekou/DO11
VPS_HOST ?= vpn
RELAY_PORT ?= 8443
TUNNEL_PORT ?= 9443

# Ansible не читает ansible.cfg из world-writable /mnt/d, поэтому рабочий
# каталог держим на ext4 в домашнем каталоге Debian.
ANSIBLE_SRC := src/ansible
ANSIBLE_WORK := $(HOME)/DO11/ansible
ANSIBLE := cd $(ANSIBLE_WORK) && uv run

.PHONY: help deps ansible-sync sync hypervisor plan infra nodes cluster platform images apps verify reset upgrade test public relay tunnel acme site clean

help:
	@echo "make deps       — рабочая копия Ansible, uv sync и коллекции"
	@echo "make sync       — rsync src/ на гипервизор"
	@echo "make hypervisor — пакеты, libvirt, docker, kubectl, helm, tofu, newman"
	@echo "make plan       — tofu plan, файл остаётся на гипервизоре"
	@echo "make infra      — tofu apply, VM и inventory"
	@echo "make nodes      — подготовка трёх VM"
	@echo "make cluster    — nodes + k3s HA"
	@echo "make platform   — MetalLB, ingress-nginx, cert-manager, registry, monitoring"
	@echo "make images     — сборка и push семи образов"
	@echo "make apps       — манифесты приложения и wildcard-сертификат"
	@echo "make verify     — проверка кластера и приложения"
	@echo "make reset      — снос кластера в обратном порядке"
	@echo "make upgrade    — обновление версий k3s и helm-чартов"
	@echo "make test       — newman"
	@echo "make public     — резерв: Windows portproxy и socat до MetalLB"
	@echo "make relay      — VPS: nginx stream $(RELAY_PORT) -> туннель $(TUNNEL_PORT)"
	@echo "make tunnel     — гипервизор: обратный SSH-туннель на VPS"
	@echo "make acme       — регистрация acme-dns"

ansible-sync:
	mkdir -p $(ANSIBLE_WORK)
	rsync -a --delete --chmod=D755,F644 --exclude '.venv/' --exclude 'inventory.yml' $(ANSIBLE_SRC)/ $(ANSIBLE_WORK)/
	test -f $(ANSIBLE_WORK)/inventory.yml || cp $(ANSIBLE_WORK)/inventory.example.yml $(ANSIBLE_WORK)/inventory.yml

deps: ansible-sync
	cd $(ANSIBLE_WORK) && uv sync
	$(ANSIBLE) ansible-galaxy collection install -r requirements.yml

sync:
	src/scripts/sync.sh

hypervisor: sync ansible-sync
	$(ANSIBLE) ansible-playbook provisioning.yaml --tags hypervisor --ask-become-pass

plan: sync
	ssh $(HYPERVISOR) 'cd $(REMOTE_ROOT)/src/opentofu && tofu init && tofu plan -out=do11.tfplan'

infra: sync ansible-sync
	ssh $(HYPERVISOR) 'cd $(REMOTE_ROOT)/src/opentofu && tofu init && tofu apply -auto-approve'
	ssh $(HYPERVISOR) 'cd $(REMOTE_ROOT)/src/opentofu && tofu output -raw inventory' > $(ANSIBLE_WORK)/inventory.yml
	chmod 600 $(ANSIBLE_WORK)/inventory.yml

nodes: ansible-sync
	$(ANSIBLE) ansible-playbook provisioning.yaml --tags nodes --ask-become-pass

cluster: ansible-sync
	$(ANSIBLE) ansible-playbook provisioning.yaml --tags nodes,k3s --ask-become-pass

platform: sync ansible-sync
	$(ANSIBLE) ansible-playbook provisioning.yaml --tags platform

images: sync
	ssh $(HYPERVISOR) 'bash $(REMOTE_ROOT)/src/scripts/build-images.sh'

apps: sync ansible-sync
	$(ANSIBLE) ansible-playbook provisioning.yaml --tags apps

verify: ansible-sync
	$(ANSIBLE) ansible-playbook validation.yaml

reset: ansible-sync
	$(ANSIBLE) ansible-playbook reset.yaml

upgrade: sync ansible-sync
	$(ANSIBLE) ansible-playbook upgrade.yaml

test:
	src/scripts/newman.sh

public:
	ssh -t $(HYPERVISOR) 'sudo bash $(REMOTE_ROOT)/src/scripts/public-access.sh'

relay:
	ssh $(VPS_HOST) 'sudo bash -s' < src/scripts/vps-relay.sh

tunnel:
	src/scripts/tunnel.sh

acme:
	src/scripts/acme-dns-register.sh

site: deps hypervisor infra cluster platform images apps verify relay tunnel test

clean:
	rm -rf $(ANSIBLE_WORK)/.venv $(ANSIBLE_WORK)/collections
