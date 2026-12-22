terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.9.9"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}

# 1. Базовый образ Ubuntu, скачивается один раз
resource "libvirt_volume" "base" {
  name   = "noble-base.qcow2"
  pool   = "homelab"
  target = { format = { type = "qcow2" } }
  create = {
    content = {
      url = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
    }
  }
}

# 2. Диск ВМ: хранит только отличия от базового образа
resource "libvirt_volume" "disk" {
  name     = "node1.qcow2"
  pool     = "homelab"
  capacity = 10737418240 # 10 ГиБ
  target   = { format = { type = "qcow2" } }
  backing_store = {
    path   = libvirt_volume.base.path
    format = { type = "qcow2" }
  }
}

# 3. cloud-init: пользователь, SSH-ключ, сеть
resource "libvirt_cloudinit_disk" "init" {
  name = "node1-init"

  user_data = <<-EOF
    #cloud-config
    users:
      - name: kotik
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))}
  EOF

  meta_data = <<-EOF
    instance-id: node1
    local-hostname: node1
  EOF

  network_config = <<-EOF
    version: 2
    ethernets:
      primary:
        match:
          name: "en*"
        dhcp4: true
  EOF
}

resource "libvirt_volume" "init" {
  name = "node1-init.iso"
  pool = "homelab"
  create = {
    content = { url = libvirt_cloudinit_disk.init.path }
  }
}

# 4. Виртуальная машина
resource "libvirt_domain" "node" {
  name        = "node1"
  type        = "kvm"
  vcpu        = 2
  memory      = 2048
  memory_unit = "MiB"
  running     = true

  os       = { type = "hvm", type_arch = "x86_64", type_machine = "q35" }
  cpu      = { mode = "host-passthrough" }
  features = { acpi = true }

  devices = {
    disks = [
      {
        source = { volume = { pool = "homelab", volume = libvirt_volume.disk.name } }
        target = { dev = "vda", bus = "virtio" }
        driver = { type = "qcow2" }
      },
      {
        device = "cdrom"
        source = { volume = { pool = "homelab", volume = libvirt_volume.init.name } }
        target = { dev = "sda", bus = "sata" }
      }
    ]

    interfaces = [
      {
        model       = { type = "virtio" }
        source      = { network = { network = "default" } }
        wait_for_ip = { source = "lease", timeout = 300 }
      }
    ]

    serials  = [{ target = { port = 0 } }]
    consoles = [{ target = { type = "serial", port = 0 } }]
  }
}

# 5. IP-адрес ВМ
data "libvirt_domain_interface_addresses" "node" {
  domain = libvirt_domain.node.name
  source = "lease"
}

output "ip" {
  value = data.libvirt_domain_interface_addresses.node.interfaces[0].addrs[0].addr
}