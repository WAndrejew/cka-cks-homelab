#!/usr/bin/env python3
"""Render platform/config/lab.generated.json from lab.env.

lab.env is the only file a new operator edits. This script derives the libvirt
names, the DNS domain and the guest addresses, and writes the JSON that Ansible
and OpenTofu both read.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from ipaddress import IPv4Address, IPv4Network
from pathlib import Path

USERNAME_RE = re.compile(r"^[a-z_][a-z0-9_-]{0,31}$")
HOSTNAME_RE = re.compile(r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$")
SERIAL_RE = re.compile(r"^[0-9]{8}(\.[0-9]+)?$")
PUBLIC_KEY_RE = re.compile(r"^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256) [A-Za-z0-9+/=]+( [^\"\n]+)?$")
PASSWORD_HASH_RE = re.compile(r"^[A-Za-z0-9./$]+$")
CODENAME_RE = re.compile(r"^[a-z]{3,32}$")
IMAGE_VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+$")
IMAGE_ARCH_RE = re.compile(r"^[a-z0-9]+$")
NAME_PREFIX_RE = re.compile(r"^[a-z][a-z0-9-]{0,10}$")
BRIDGE_RE = re.compile(r"^[a-z][a-z0-9-]{0,14}$")
MAC_PREFIX_RE = re.compile(r"^[0-9a-f]{2}(:[0-9a-f]{2}){4}$")
DOMAIN_RE = re.compile(
    r"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$"
)
POOL_PATH_RE = re.compile(r"^/[A-Za-z0-9_./-]+$")
LOCALE_RE = re.compile(r"^[A-Za-z0-9_.@+-]+$")
KEYBOARD_RE = re.compile(r"^[A-Za-z0-9_-]+$")
K8S_MINOR_RE = re.compile(r"^[0-9]+\.[0-9]+$")
PACKAGE_RE = re.compile(r"^[0-9A-Za-z.+~:-]+$")
CHECKSUM_RE = re.compile(r"^sha256:[0-9a-f]{64}$")
FINGERPRINT_RE = re.compile(r"^[0-9A-F]{40}$")
DISTRIBUTION_RE = re.compile(r"^[A-Za-z0-9 ._-]+$")
OS_ID_RE = re.compile(r"^[a-z0-9._-]+$")
HOST_ARCH_RE = re.compile(r"^[A-Za-z0-9_]+$")
MODULE_RE = re.compile(r"^[A-Za-z0-9_-]+$")

DEFAULTS = {
    "TIMEZONE": "Europe/Berlin",
    "VM_NETWORK_CIDR": "10.20.0.0/24",
    "CONTROL_PLANE_HOSTNUM": "11",
    "WORKER_HOSTNUM_BASE": "21",
    "DHCP_RANGE_START": "100",
    "DHCP_RANGE_END": "199",
    "KUBERNETES_POD_CIDR": "10.244.0.0/16",
    "KUBERNETES_SERVICE_CIDR": "10.96.0.0/12",
    "WORKER_COUNT": "1",
    "CONTROL_PLANE_VCPU": "2",
    "CONTROL_PLANE_MEMORY_MIB": "2560",
    "CONTROL_PLANE_DISK_GIB": "30",
    "WORKER_VCPU": "2",
    "WORKER_MEMORY_MIB": "2560",
    "WORKER_DISK_GIB": "40",
    "UBUNTU_CLOUD_IMAGE_SERIAL": "20261108",
    "UBUNTU_CLOUD_IMAGE_CODENAME": "resolute",
    "UBUNTU_CLOUD_IMAGE_VERSION": "26.04",
    "UBUNTU_CLOUD_IMAGE_ARCH": "amd64",
    "VM_NAME_PREFIX": "k8s",
    "LIBVIRT_BRIDGE": "virbr-k8s",
    "MAC_PREFIX": "52:54:00:20:00",
    "AUTOINSTALL_LOCALE": "en_US.UTF-8",
    "KEYBOARD_LAYOUT": "us",
    "KEYBOARD_VARIANT": "altgr-intl",
    "KUBERNETES_MINOR_VERSION": "1.37",
    "KUBERNETES_PACKAGE_VERSION": "1.37.3-1.1",
    # cri-tools tracks the Kubernetes minor version, not the kubelet patch.
    # The v1.37 index has 1.37.0-1.1 and no 1.37.3-1.1 (verified 2026-11-30).
    "CRI_TOOLS_VERSION": "1.37.0-1.1",
    "CONTAINERD_VERSION": "2.2.2-0ubuntu1.2",
    "KUBERNETES_APT_KEY_CHECKSUM": "sha256:7627818cf7bae52f9008c93e8b1f961f53dea11d40891778de216fb1b43be54d",
    "KUBERNETES_APT_KEY_FINGERPRINT": "DE15B14486CD377B9E876E1A234654DA9A296436",
    "HOST_DISTRIBUTION": "Ubuntu",
    "HOST_DISTRIBUTION_VERSION": "26.04",
    "HOST_ARCH": "x86_64",
    "HOST_MIN_MEMORY_MB": "7000",
    "HOST_MIN_AVAILABLE_MEMORY_MB": "5200",
    "HOST_MIN_STORAGE_FREE_GB": "80",
    "MAX_TOTAL_VM_MEMORY_MIB": "5632",
    "ZRAM_SIZE_MIB": "2048",
    "KVM_MODULES": "kvm,kvm_intel",
}


def fail(message: str) -> None:
    print(f"ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)


def load_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for line_number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if "=" not in line:
            fail(f"{path}:{line_number}: expected KEY=value")
        key, value = line.split("=", 1)
        key = key.strip()
        if not re.fullmatch(r"[A-Z][A-Z0-9_]*", key):
            fail(f"{path}:{line_number}: invalid key {key!r}")
        values[key] = value.strip().strip('"').strip("'")
    return values


def require(env: dict[str, str], key: str) -> str:
    value = env.get(key, "").strip()
    if not value:
        fail(f"{key} is required in lab.env")
    return value


def optional(env: dict[str, str], key: str) -> str:
    value = env.get(key, "").strip()
    return value or DEFAULTS[key]


def require_match(value: str, pattern: re.Pattern[str], label: str) -> str:
    if not pattern.fullmatch(value):
        fail(f"{label} has an unexpected form: {value!r}")
    return value


def parse_ipv4(value: str, label: str) -> IPv4Address:
    try:
        return IPv4Address(value)
    except ValueError:
        fail(f"{label} must be an IPv4 address, got {value!r}")
    raise AssertionError


def parse_network(value: str, label: str) -> IPv4Network:
    try:
        network = IPv4Network(value, strict=True)
    except ValueError:
        fail(f"{label} must be a strict IPv4 network, got {value!r}")
    return network


def parse_int(value: str, label: str, low: int, high: int) -> int:
    if not re.fullmatch(r"[0-9]+", value):
        fail(f"{label} must be an integer, got {value!r}")
    number = int(value)
    if number < low or number > high:
        fail(f"{label} must be between {low} and {high}, got {number}")
    return number


def address_at(network: IPv4Network, hostnum: int) -> str:
    if network.prefixlen != 24:
        fail(f"{network} must be a /24 so guest addresses are a host number in the last octet")
    octets = str(network.network_address).split(".")
    return f"{octets[0]}.{octets[1]}.{octets[2]}.{hostnum}"


def mac_for(prefix: str, hostnum: int) -> str:
    # The last octet is the host number written as two decimal digits, matching the
    # reservations already created for host 11 (…:11) and host 21 (…:21).
    return f"{prefix}:{hostnum:02d}"


def image_filename(version: str, arch: str) -> str:
    return f"ubuntu-{version}-server-cloudimg-{arch}.img"


def image_path(env: dict[str, str], serial: str, codename: str, version: str, arch: str) -> str:
    configured = env.get("UBUNTU_CLOUD_IMAGE_PATH", "").strip()
    if configured:
        return configured
    cache_root = os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return f"{cache_root}/homelab/images/{codename}-{serial}/{image_filename(version, arch)}"


def parse_modules(value: str) -> list[str]:
    parts = [part.strip() for part in value.split(",") if part.strip()]
    if not parts:
        fail("KVM_MODULES must list at least one module")
    for part in parts:
        require_match(part, MODULE_RE, "KVM_MODULES")
    return parts


def build(env: dict[str, str], public_key: str) -> dict[str, object]:
    username = require(env, "ADMIN_USERNAME")
    hostname = require(env, "HYPERVISOR_HOSTNAME")
    host_ip = str(parse_ipv4(require(env, "HOST_IP"), "HOST_IP"))
    if not USERNAME_RE.fullmatch(username):
        fail("ADMIN_USERNAME must match ^[a-z_][a-z0-9_-]{0,31}$")
    if not HOSTNAME_RE.fullmatch(hostname):
        fail("HYPERVISOR_HOSTNAME must be a single DNS label (lowercase)")
    if not PUBLIC_KEY_RE.fullmatch(public_key):
        fail("SSH public key must be one ssh-ed25519, ssh-rsa or ecdsa-sha2-nistp256 line")

    ssh_alias = env.get("SSH_ALIAS", "").strip() or hostname
    if not HOSTNAME_RE.fullmatch(ssh_alias):
        fail("SSH_ALIAS must be a single DNS label (lowercase)")

    lan_value = env.get("LAN_CIDR", "").strip()
    if lan_value:
        lan = parse_network(lan_value, "LAN_CIDR")
    else:
        octets = host_ip.split(".")
        lan = parse_network(f"{octets[0]}.{octets[1]}.{octets[2]}.0/24", "derived LAN_CIDR")
    if IPv4Address(host_ip) not in lan:
        fail(f"HOST_IP {host_ip} is not inside LAN_CIDR {lan}")

    timezone = optional(env, "TIMEZONE")
    if not re.fullmatch(r"[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)+", timezone) and timezone != "UTC":
        fail(f"TIMEZONE must look like Europe/Berlin, got {timezone!r}")

    vm_network = parse_network(optional(env, "VM_NETWORK_CIDR"), "VM_NETWORK_CIDR")
    if vm_network.prefixlen != 24:
        fail("VM_NETWORK_CIDR must be a /24")
    pod_network = parse_network(optional(env, "KUBERNETES_POD_CIDR"), "KUBERNETES_POD_CIDR")
    service_network = parse_network(optional(env, "KUBERNETES_SERVICE_CIDR"), "KUBERNETES_SERVICE_CIDR")
    for left, right, left_name, right_name in (
        (vm_network, lan, "VM_NETWORK_CIDR", "LAN_CIDR"),
        (vm_network, pod_network, "VM_NETWORK_CIDR", "KUBERNETES_POD_CIDR"),
        (vm_network, service_network, "VM_NETWORK_CIDR", "KUBERNETES_SERVICE_CIDR"),
        (pod_network, service_network, "KUBERNETES_POD_CIDR", "KUBERNETES_SERVICE_CIDR"),
    ):
        if left.overlaps(right):
            fail(f"{left_name} {left} overlaps {right_name} {right}")

    control_hostnum = parse_int(optional(env, "CONTROL_PLANE_HOSTNUM"), "CONTROL_PLANE_HOSTNUM", 2, 99)
    worker_base = parse_int(optional(env, "WORKER_HOSTNUM_BASE"), "WORKER_HOSTNUM_BASE", 2, 98)
    dhcp_start = parse_int(optional(env, "DHCP_RANGE_START"), "DHCP_RANGE_START", 2, 253)
    dhcp_end = parse_int(optional(env, "DHCP_RANGE_END"), "DHCP_RANGE_END", 2, 254)
    if dhcp_start > dhcp_end:
        fail("DHCP_RANGE_START must not exceed DHCP_RANGE_END")
    worker_count = parse_int(optional(env, "WORKER_COUNT"), "WORKER_COUNT", 0, 2)
    reserved = [control_hostnum] + [worker_base + index for index in range(2)]
    if len(set(reserved)) != len(reserved):
        fail("control-plane and worker host numbers must be unique")
    for hostnum in reserved:
        if dhcp_start <= hostnum <= dhcp_end:
            fail(f"host number {hostnum} falls inside the DHCP range {dhcp_start}-{dhcp_end}")

    serial = require_match(optional(env, "UBUNTU_CLOUD_IMAGE_SERIAL"), SERIAL_RE, "UBUNTU_CLOUD_IMAGE_SERIAL")
    codename = require_match(
        optional(env, "UBUNTU_CLOUD_IMAGE_CODENAME"), CODENAME_RE, "UBUNTU_CLOUD_IMAGE_CODENAME"
    )
    image_version = require_match(
        optional(env, "UBUNTU_CLOUD_IMAGE_VERSION"), IMAGE_VERSION_RE, "UBUNTU_CLOUD_IMAGE_VERSION"
    )
    image_arch = require_match(optional(env, "UBUNTU_CLOUD_IMAGE_ARCH"), IMAGE_ARCH_RE, "UBUNTU_CLOUD_IMAGE_ARCH")
    name_prefix = require_match(optional(env, "VM_NAME_PREFIX"), NAME_PREFIX_RE, "VM_NAME_PREFIX")
    bridge = require_match(optional(env, "LIBVIRT_BRIDGE"), BRIDGE_RE, "LIBVIRT_BRIDGE")
    mac_prefix = require_match(optional(env, "MAC_PREFIX").lower(), MAC_PREFIX_RE, "MAC_PREFIX")
    locale = require_match(optional(env, "AUTOINSTALL_LOCALE"), LOCALE_RE, "AUTOINSTALL_LOCALE")
    keyboard_layout = require_match(optional(env, "KEYBOARD_LAYOUT"), KEYBOARD_RE, "KEYBOARD_LAYOUT")
    keyboard_variant = require_match(optional(env, "KEYBOARD_VARIANT"), KEYBOARD_RE, "KEYBOARD_VARIANT")
    k8s_minor = require_match(optional(env, "KUBERNETES_MINOR_VERSION"), K8S_MINOR_RE, "KUBERNETES_MINOR_VERSION")
    k8s_package = require_match(
        optional(env, "KUBERNETES_PACKAGE_VERSION"), PACKAGE_RE, "KUBERNETES_PACKAGE_VERSION"
    )
    cri_tools_version = require_match(optional(env, "CRI_TOOLS_VERSION"), PACKAGE_RE, "CRI_TOOLS_VERSION")
    containerd_version = require_match(optional(env, "CONTAINERD_VERSION"), PACKAGE_RE, "CONTAINERD_VERSION")
    apt_checksum = require_match(
        optional(env, "KUBERNETES_APT_KEY_CHECKSUM"), CHECKSUM_RE, "KUBERNETES_APT_KEY_CHECKSUM"
    )
    apt_fingerprint = require_match(
        optional(env, "KUBERNETES_APT_KEY_FINGERPRINT"), FINGERPRINT_RE, "KUBERNETES_APT_KEY_FINGERPRINT"
    )
    host_distribution = require_match(optional(env, "HOST_DISTRIBUTION"), DISTRIBUTION_RE, "HOST_DISTRIBUTION")
    host_os_id = env.get("HOST_OS_ID", "").strip() or host_distribution.lower()
    require_match(host_os_id, OS_ID_RE, "HOST_OS_ID")
    host_distribution_version = require_match(
        optional(env, "HOST_DISTRIBUTION_VERSION"), IMAGE_VERSION_RE, "HOST_DISTRIBUTION_VERSION"
    )
    host_arch = require_match(optional(env, "HOST_ARCH"), HOST_ARCH_RE, "HOST_ARCH")
    domain = env.get("VM_DNS_DOMAIN", "").strip() or f"{hostname}.internal"
    require_match(domain, DOMAIN_RE, "VM_DNS_DOMAIN")
    pool_path = env.get("LIBVIRT_POOL_PATH", "").strip() or f"/var/lib/libvirt/pools/{hostname}"
    if ".." in pool_path or not POOL_PATH_RE.fullmatch(pool_path):
        fail(f"LIBVIRT_POOL_PATH must be an absolute path without '..', got {pool_path!r}")

    identity = os.path.expanduser(
        env.get("SSH_IDENTITY_FILE", "").strip() or str(Path.home() / ".ssh" / "id_ed25519")
    )
    control_name = f"{name_prefix}-cp-01"
    require_match(control_name, HOSTNAME_RE, "control-plane name")
    workers = []
    for index in range(2):
        hostnum = worker_base + index
        worker_name = f"{name_prefix}-wk-{index + 1:02d}"
        require_match(worker_name, HOSTNAME_RE, "worker name")
        workers.append(
            {
                "name": worker_name,
                "hostnum": hostnum,
                "ipv4": address_at(vm_network, hostnum),
                "mac": mac_for(mac_prefix, hostnum),
            }
        )
    active = [control_name] + [worker["name"] for worker in workers[:worker_count]]

    return {
        "admin_username": username,
        "hypervisor_hostname": hostname,
        "ssh_alias": ssh_alias,
        "ssh_identity_file": identity,
        "host_ip": host_ip,
        "lan_cidr": str(lan),
        "timezone": timezone,
        "vm_network_cidr": str(vm_network),
        "vm_gateway": address_at(vm_network, 1),
        "dhcp_host_start": dhcp_start,
        "dhcp_host_end": dhcp_end,
        "dhcp_range_start": address_at(vm_network, dhcp_start),
        "dhcp_range_end": address_at(vm_network, dhcp_end),
        "libvirt_pool_name": hostname,
        "libvirt_pool_path": pool_path,
        "libvirt_network_name": f"{name_prefix}-{hostname}",
        "libvirt_bridge": bridge,
        "vm_dns_domain": domain,
        "libvirt_uri": f"qemu+sshcmd://{username}@{ssh_alias}/system",
        "vm_name_prefix": name_prefix,
        "mac_prefix": mac_prefix,
        "kubernetes_pod_cidr": str(pod_network),
        "kubernetes_service_cidr": str(service_network),
        "ubuntu_cloud_image_serial": serial,
        "ubuntu_cloud_image_codename": codename,
        "ubuntu_cloud_image_version": image_version,
        "ubuntu_cloud_image_arch": image_arch,
        "ubuntu_cloud_image_filename": image_filename(image_version, image_arch),
        "ubuntu_cloud_image_path": image_path(env, serial, codename, image_version, image_arch),
        "autoinstall_locale": locale,
        "keyboard_layout": keyboard_layout,
        "keyboard_variant": keyboard_variant,
        "kubernetes_minor_version": k8s_minor,
        "kubernetes_package_version": k8s_package,
        "cri_tools_version": cri_tools_version,
        "containerd_version": containerd_version,
        "kubernetes_apt_key_checksum": apt_checksum,
        "kubernetes_apt_key_fingerprint": apt_fingerprint,
        "host_distribution": host_distribution,
        "host_os_id": host_os_id,
        "host_distribution_version": host_distribution_version,
        "host_arch": host_arch,
        "host_min_memory_mb": parse_int(optional(env, "HOST_MIN_MEMORY_MB"), "HOST_MIN_MEMORY_MB", 1024, 1048576),
        "host_min_available_memory_mb": parse_int(
            optional(env, "HOST_MIN_AVAILABLE_MEMORY_MB"), "HOST_MIN_AVAILABLE_MEMORY_MB", 512, 1048576
        ),
        "host_min_storage_free_gb": parse_int(
            optional(env, "HOST_MIN_STORAGE_FREE_GB"), "HOST_MIN_STORAGE_FREE_GB", 10, 100000
        ),
        "max_total_vm_memory_mib": parse_int(
            optional(env, "MAX_TOTAL_VM_MEMORY_MIB"), "MAX_TOTAL_VM_MEMORY_MIB", 2048, 65536
        ),
        "zram_size_mib": parse_int(optional(env, "ZRAM_SIZE_MIB"), "ZRAM_SIZE_MIB", 0, 65536),
        "kvm_modules": parse_modules(optional(env, "KVM_MODULES")),
        "ssh_authorized_keys": [public_key],
        "worker_count": worker_count,
        "control_plane_vcpu": parse_int(optional(env, "CONTROL_PLANE_VCPU"), "CONTROL_PLANE_VCPU", 1, 8),
        "control_plane_memory_mib": parse_int(
            optional(env, "CONTROL_PLANE_MEMORY_MIB"), "CONTROL_PLANE_MEMORY_MIB", 1024, 6144
        ),
        "control_plane_disk_gib": parse_int(
            optional(env, "CONTROL_PLANE_DISK_GIB"), "CONTROL_PLANE_DISK_GIB", 15, 150
        ),
        "worker_vcpu": parse_int(optional(env, "WORKER_VCPU"), "WORKER_VCPU", 1, 8),
        "worker_memory_mib": parse_int(optional(env, "WORKER_MEMORY_MIB"), "WORKER_MEMORY_MIB", 1024, 6144),
        "worker_disk_gib": parse_int(optional(env, "WORKER_DISK_GIB"), "WORKER_DISK_GIB", 15, 150),
        "control_plane": {
            "name": control_name,
            "hostnum": control_hostnum,
            "ipv4": address_at(vm_network, control_hostnum),
            "mac": mac_for(mac_prefix, control_hostnum),
        },
        "workers": workers,
        "active_nodes": active,
    }


def offline_env() -> dict[str, str]:
    return {
        "ADMIN_USERNAME": "labadmin",
        "HYPERVISOR_HOSTNAME": "hypervisor-host",
        "HOST_IP": "192.0.2.10",
        "UBUNTU_CLOUD_IMAGE_PATH": "/tmp/homelab-test/ubuntu-26.04-server-cloudimg-amd64.img",
    }


OFFLINE_PUBLIC_KEY = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOfflineTestKeyOnly test@example"


def render_user_data(lab: dict[str, object], password_hash: str) -> str:
    if not PASSWORD_HASH_RE.fullmatch(password_hash):
        fail("password hash contains characters that cannot be placed in user-data")
    key = lab["ssh_authorized_keys"]
    if not isinstance(key, list) or len(key) != 1 or not isinstance(key[0], str):
        fail("lab JSON must contain exactly one SSH public key")
    if '"' in key[0] or '"' in password_hash:
        fail("SSH public key and password hash must not contain double quotes")
    return f"""#cloud-config
# Generated by scripts/lab.sh from lab.env. Do not edit by hand.
autoinstall:
  version: 1
  locale: {lab["autoinstall_locale"]}
  keyboard:
    layout: {lab["keyboard_layout"]}
    variant: {lab["keyboard_variant"]}
  timezone: {lab["timezone"]}
  identity:
    hostname: {lab["hypervisor_hostname"]}
    username: "{lab["admin_username"]}"
    realname: "Homelab Administrator"
    password: "{password_hash}"
  ssh:
    install-server: true
    allow-pw: false
    authorized-keys:
      - "{key[0]}"
  storage:
    layout:
      name: direct
      match:
        size: largest
  updates: security
  packages: []
"""


GUEST_SSH_FILES = ("k8scp.conf", "k8swk.conf", "k8swk-02.conf")
WORKER_SSH_ALIASES = ("k8swk", "k8swk-02")


def ssh_host_block(lab: dict[str, object], aliases: list[str], address: str) -> str:
    names: list[str] = []
    for alias in aliases:
        if alias not in names:
            names.append(alias)
    if not names:
        fail("SSH host block needs an alias")
    return (
        f"Host {' '.join(names)}\n"
        f"    HostName {address}\n"
        f"    User {lab['admin_username']}\n"
        f"    ProxyJump {lab['ssh_alias']}\n"
        f"    IdentityFile {lab['ssh_identity_file']}\n"
        "    IdentitiesOnly yes\n"
    )


def guest_ssh_documents(lab: dict[str, object]) -> dict[str, str]:
    control = lab["control_plane"]
    workers = lab["workers"]
    count = lab["worker_count"]
    hypervisor_alias = lab["ssh_alias"]
    if not isinstance(control, dict) or not isinstance(workers, list) or not isinstance(count, int):
        fail("lab JSON is missing guest addresses")
    if not isinstance(hypervisor_alias, str):
        fail("lab JSON is missing the SSH alias")
    if count > len(WORKER_SSH_ALIASES):
        fail("worker_count exceeds the guest SSH alias list")

    cp_name = control.get("name")
    cp_ip = control.get("ipv4")
    if not isinstance(cp_name, str) or not isinstance(cp_ip, str):
        fail("lab JSON control plane is missing a name or address")
    if hypervisor_alias in ("k8scp", cp_name):
        fail(f"guest SSH alias collides with the hypervisor alias {hypervisor_alias}")

    documents = {"k8scp.conf": ssh_host_block(lab, ["k8scp", cp_name], cp_ip)}
    for index, worker in enumerate(workers[:count]):
        if not isinstance(worker, dict):
            fail("lab JSON worker is missing a name")
        name = worker.get("name")
        ip = worker.get("ipv4")
        if not isinstance(name, str) or not isinstance(ip, str):
            fail("lab JSON worker is missing a name or address")
        short = WORKER_SSH_ALIASES[index]
        if hypervisor_alias in (short, name):
            fail(f"guest SSH alias collides with the hypervisor alias {hypervisor_alias}")
        filename = "k8swk.conf" if index == 0 else f"k8swk-{index + 1:02d}.conf"
        documents[filename] = ssh_host_block(lab, [short, name], ip)
    return documents


def write_guest_ssh_configs(directory: Path, lab: dict[str, object]) -> list[Path]:
    directory.mkdir(parents=True, exist_ok=True)
    documents = guest_ssh_documents(lab)
    written: list[Path] = []
    for name in GUEST_SSH_FILES:
        path = directory / name
        content = documents.get(name)
        if content is None:
            path.unlink(missing_ok=True)
            continue
        path.write_text(content, encoding="utf-8")
        os.chmod(path, 0o600)
        written.append(path)
    return written


def render_ssh_config(lab: dict[str, object]) -> str:
    network = IPv4Network(str(lab["vm_network_cidr"]))
    octets = str(network.network_address).split(".")
    pattern = f"{octets[0]}.{octets[1]}.{octets[2]}.*"
    alias = lab["ssh_alias"]
    identity = lab["ssh_identity_file"]
    user = lab["admin_username"]
    return (
        f"Host {alias}\n"
        f"    HostName {lab['host_ip']}\n"
        f"    User {user}\n"
        f"    IdentityFile {identity}\n"
        "    IdentitiesOnly yes\n"
        "    ServerAliveInterval 30\n"
        "\n"
        f"Host {pattern}\n"
        f"    User {user}\n"
        f"    ProxyJump {alias}\n"
        f"    IdentityFile {identity}\n"
        "    IdentitiesOnly yes\n"
    )


def render_guest_inventory(lab: dict[str, object]) -> str:
    control = lab["control_plane"]
    workers = lab["workers"]
    count = lab["worker_count"]
    if not isinstance(control, dict) or not isinstance(control.get("name"), str):
        fail("lab JSON is missing the control-plane name")
    if not isinstance(workers, list) or not isinstance(count, int):
        fail("lab JSON is missing the worker list")
    lines = [
        "---",
        "all:",
        "  children:",
        "    k8s_control_plane:",
        "      hosts:",
        f"        {control['name']}:",
        "    k8s_workers:",
    ]
    selected = workers[:count]
    if not selected:
        lines.append("      hosts: {}")
    else:
        lines.append("      hosts:")
        for worker in selected:
            if not isinstance(worker, dict) or not isinstance(worker.get("name"), str):
                fail("lab JSON worker is missing a name")
            lines.append(f"        {worker['name']}:")
    lines.append("")
    return "\n".join(lines)


def write_json(path: Path, payload: dict[str, object]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    print(path)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--env", type=Path, help="lab.env to read")
    parser.add_argument("--offline", action="store_true", help="write the committed offline fixture values")
    parser.add_argument("--public-key", help="SSH public key line; read from the identity file when omitted")
    parser.add_argument("--json-out", type=Path, help="write lab.generated.json here")
    parser.add_argument("--json", type=Path, help="existing lab JSON, for user-data and ssh config")
    parser.add_argument("--user-data-out", type=Path)
    parser.add_argument("--password-hash")
    parser.add_argument("--ssh-config-out", type=Path)
    parser.add_argument(
        "--guest-ssh-dir",
        type=Path,
        help="write k8scp.conf and k8swk.conf into this directory",
    )
    parser.add_argument("--inventory-out", type=Path, help="write the guest inventory snippet")
    return parser.parse_args()


def load_lab(args: argparse.Namespace) -> dict[str, object]:
    if args.json is not None:
        return json.loads(args.json.read_text(encoding="utf-8"))
    if args.offline:
        return build(offline_env(), OFFLINE_PUBLIC_KEY)
    if args.env is None:
        fail("pass --env or --offline")
    env = load_env(args.env)
    public_key = args.public_key
    if not public_key:
        identity = os.path.expanduser(
        env.get("SSH_IDENTITY_FILE", "").strip() or str(Path.home() / ".ssh" / "id_ed25519")
    )
        pub = Path(identity + ".pub")
        if not pub.is_file():
            fail(f"SSH public key not found at {pub}. Run ./scripts/lab.sh so it can create one.")
        public_key = pub.read_text(encoding="utf-8").strip()
    return build(env, public_key)


def main() -> None:
    args = parse_args()
    lab = load_lab(args)
    if args.json_out is not None:
        write_json(args.json_out, lab)
    if args.user_data_out is not None:
        if not args.password_hash:
            fail("--password-hash is required with --user-data-out")
        args.user_data_out.parent.mkdir(parents=True, exist_ok=True)
        args.user_data_out.write_text(render_user_data(lab, args.password_hash), encoding="utf-8")
        os.chmod(args.user_data_out, 0o600)
        print(args.user_data_out)
    if args.ssh_config_out is not None:
        args.ssh_config_out.parent.mkdir(parents=True, exist_ok=True)
        args.ssh_config_out.write_text(render_ssh_config(lab), encoding="utf-8")
        os.chmod(args.ssh_config_out, 0o600)
        print(args.ssh_config_out)
    if args.guest_ssh_dir is not None:
        for path in write_guest_ssh_configs(args.guest_ssh_dir, lab):
            print(path)
    if args.inventory_out is not None:
        args.inventory_out.parent.mkdir(parents=True, exist_ok=True)
        args.inventory_out.write_text(render_guest_inventory(lab), encoding="utf-8")
        os.chmod(args.inventory_out, 0o644)
        print(args.inventory_out)


if __name__ == "__main__":
    main()
