#!/usr/bin/env python3
"""Check `ufw status verbose`: routed default is deny, and the LAN deny precedes the guest allow."""

import sys


def main() -> int:
    if len(sys.argv) != 3:
        print("usage: check_ufw_forward_policy.py <lan-cidr> <vm-cidr>", file=sys.stderr)
        return 2
    lan, vm = sys.argv[1], sys.argv[2]
    text = sys.stdin.read()
    if "deny (routed)" not in text:
        print("UFW default routed policy is not deny", file=sys.stderr)
        return 1
    forward = [line for line in text.splitlines() if "FWD" in line]
    deny_at = next(
        (
            index
            for index, line in enumerate(forward)
            if "DENY FWD" in line and lan in line and vm in line
        ),
        None,
    )
    allow_at = next(
        (
            index
            for index, line in enumerate(forward)
            if "ALLOW FWD" in line and vm in line and lan not in line
        ),
        None,
    )
    if deny_at is None or allow_at is None or deny_at > allow_at:
        print(
            "routed LAN deny is missing or listed after the general guest forward allow",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
