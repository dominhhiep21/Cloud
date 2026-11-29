#!/usr/bin/env python3
import json
import os
import tempfile
import xml.etree.ElementTree as ET
import xmlrpc.client

AUTH_FILE = "/var/lib/one/.one/one_auth"
ENDPOINT = "http://127.0.0.1:2633/RPC2"
TARGETS_FILE = "/etc/prometheus/targets/vms.json"


def main():
    with open(AUTH_FILE) as f:
        auth = f.read().strip()

    server = xmlrpc.client.ServerProxy(ENDPOINT, allow_none=True)
    method = getattr(server, "one.vmpool.info")
    response = method(auth, -2, -1, -1, -1)
    if not response[0]:
        raise SystemExit(response[1])
    payload = response[1]

    root = ET.fromstring(payload)
    targets = []

    for vm in root.findall("VM"):
        name = vm.findtext("NAME") or ""
        state = vm.findtext("STATE")
        lcm_state = vm.findtext("LCM_STATE")

        if state != "3" or lcm_state != "3":
            continue
        if not (name.startswith("ubuntu-web") or name.startswith("autoscale-")):
            continue

        ip = None
        for nic in vm.findall("./TEMPLATE/NIC"):
            ip = nic.findtext("IP")
            if ip:
                break

        if ip:
            targets.append({
                "targets": [f"{ip}:9100"],
                "labels": {
                    "vm_name": name,
                    "role": "web",
                },
            })

    os.makedirs(os.path.dirname(TARGETS_FILE), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(TARGETS_FILE), prefix=".vms-", text=True)
    with os.fdopen(fd, "w") as f:
        json.dump(targets, f, indent=2)
        f.write("\n")
    os.chmod(tmp, 0o644)
    os.replace(tmp, TARGETS_FILE)
    print(f"targets={len(targets)}", flush=True)


if __name__ == "__main__":
    main()
