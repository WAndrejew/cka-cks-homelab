#!/usr/bin/env python3
"""Read-only IPv4 overlap check between planned CIDRs and existing routes/addresses.

Usage: check_cidr_overlap.py [--exclude-dev DEV ...] CIDR [CIDR ...]

Exit codes: 0 = no overlap, 1 = overlap detected, 2 = usage or runtime error.
Uses only the Python standard library and iproute2 JSON output.
"""

import argparse
import ipaddress
import json
import subprocess
import sys


def ip_json(kind):
    result = subprocess.run(
        ["ip", "-j", "-4", kind, "show"],
        check=True,
        capture_output=True,
        text=True,
    )
    return json.loads(result.stdout or "[]")


def existing_networks(excluded_devices):
    networks = []
    for route in ip_json("route"):
        device = route.get("dev", "")
        destination = route.get("dst", "")
        if device in excluded_devices or destination in ("", "default"):
            continue
        try:
            network = ipaddress.ip_network(destination, strict=False)
        except ValueError:
            continue
        networks.append((network, f"route {destination} dev {device}"))
    for link in ip_json("addr"):
        device = link.get("ifname", "")
        if device in excluded_devices:
            continue
        for address in link.get("addr_info", []):
            if address.get("family") != "inet":
                continue
            interface = ipaddress.ip_interface(f"{address['local']}/{address['prefixlen']}")
            networks.append((interface.network, f"address {interface} dev {device}"))
    return networks


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--exclude-dev", action="append", default=[])
    parser.add_argument("cidrs", nargs="+")
    args = parser.parse_args()

    try:
        planned = [ipaddress.ip_network(cidr, strict=True) for cidr in args.cidrs]
        existing = existing_networks(set(args.exclude_dev))
    except (ValueError, OSError, subprocess.CalledProcessError, json.JSONDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    conflicts = []
    for index, first in enumerate(planned):
        for second in planned[index + 1:]:
            if first.overlaps(second):
                conflicts.append(f"planned {first} overlaps planned {second}")
    for network in planned:
        for existing_network, source in existing:
            if network.overlaps(existing_network):
                conflicts.append(f"planned {network} overlaps {source}")

    for conflict in conflicts:
        print(f"CONFLICT: {conflict}")
    if conflicts:
        return 1
    print("OK: no IPv4 overlap for " + ", ".join(str(n) for n in planned))
    return 0


if __name__ == "__main__":
    sys.exit(main())
