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
VM_PREFIX = "k8s"
LIBVIRT_BRIDGE = "virbr-k8s"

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


def mac_for(hostnum: int) -> str:
    # The last octet is the host number written as two decimal digits, matching the
    # reservations already created for host 11 (…:11) and host 21 (…:21).
    return f"52:54:00:20:00:{hostnum:02d}"


def image_path(env: dict[str, str], serial: str) -> str:
    configured = env.get("UBUNTU_CLOUD_IMAGE_PATH", "").strip()
    if configured:
        return configured
    cache_root = os.environ.get("XDG_CACHE_HOME") or str(Path.home() / ".cache")
    return f"{cache_root}/homelab/images/resolute-{serial}/ubuntu-26.04-server-cloudimg-amd64.img"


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

    serial = optional(env, "UBUNTU_CLOUD_IMAGE_SERIAL")
    if not SERIAL_RE.fullmatch(serial):
        fail("UBUNTU_CLOUD_IMAGE_SERIAL must look like YYYYMMDD or YYYYMMDD.N")

    identity = os.path.expanduser(
        env.get("SSH_IDENTITY_FILE", "").strip() or str(Path.home() / ".ssh" / "id_ed25519")
    )
    workers = []
    for index in range(2):
        hostnum = worker_base + index
        workers.append(
            {
                "name": f"{VM_PREFIX}-wk-{index + 1:02d}",
                "hostnum": hostnum,
                "ipv4": address_at(vm_network, hostnum),
                "mac": mac_for(hostnum),
            }
        )
    active = [f"{VM_PREFIX}-cp-01"] + [worker["name"] for worker in workers[:worker_count]]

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
        "libvirt_pool_path": f"/var/lib/libvirt/pools/{hostname}",
        "libvirt_network_name": f"{VM_PREFIX}-{hostname}",
        "libvirt_bridge": LIBVIRT_BRIDGE,
        "vm_dns_domain": f"{hostname}.internal",
        "libvirt_uri": f"qemu+sshcmd://{username}@{ssh_alias}/system",
        "vm_name_prefix": VM_PREFIX,
        "kubernetes_pod_cidr": str(pod_network),
        "kubernetes_service_cidr": str(service_network),
        "ubuntu_cloud_image_serial": serial,
        "ubuntu_cloud_image_path": image_path(env, serial),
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
            "name": f"{VM_PREFIX}-cp-01",
            "hostnum": control_hostnum,
            "ipv4": address_at(vm_network, control_hostnum),
            "mac": mac_for(control_hostnum),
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
  locale: en_US.UTF-8
  keyboard:
    layout: us
    variant: altgr-intl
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


if __name__ == "__main__":
    main()
