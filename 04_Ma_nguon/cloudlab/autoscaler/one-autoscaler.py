#!/usr/bin/env python3
import csv
import json
import os
import re
import subprocess
import time
import urllib.parse
import urllib.request

PROM = "http://127.0.0.1:9090"
TEMPLATE_ID = os.environ.get("TEMPLATE_ID", "1")

HIGH = float(os.environ.get("HIGH", "80"))
LOW = float(os.environ.get("LOW", "20"))
MIN_VMS = int(os.environ.get("MIN_VMS", "1"))
MAX_VMS = int(os.environ.get("MAX_VMS", "2"))
INTERVAL = int(os.environ.get("INTERVAL", "15"))
COOLDOWN = int(os.environ.get("COOLDOWN", "60"))
CONSEC = int(os.environ.get("CONSEC", "3"))


def onevm_rows():
    out = subprocess.check_output(["onevm", "list", "--csv"], text=True)
    return list(csv.DictReader(out.splitlines()))


def web_vms():
    rows = []
    for row in onevm_rows():
        name = (row.get("NAME") or "").strip()
        stat = (row.get("STAT") or "").strip()
        if stat.startswith("runn") and (name.startswith("ubuntu-web") or name.startswith("autoscale-")):
            rows.append(row)
    return rows


def prom_cpu():
    query = '100 - (avg by(instance) (rate(node_cpu_seconds_total{mode="idle"}[1m])) * 100)'
    url = f"{PROM}/api/v1/query?query={urllib.parse.quote(query)}"
    with urllib.request.urlopen(url, timeout=8) as response:
        payload = json.load(response)

    values = []
    for item in payload.get("data", {}).get("result", []):
        value = item.get("value")
        if value and len(value) > 1:
            values.append(float(value[1]))

    if not values:
        return None, None
    return max(values), sum(values) / len(values)


def scale_out():
    name = f"autoscale-{int(time.time())}"
    out = subprocess.check_output(
        ["onetemplate", "instantiate", TEMPLATE_ID, "--name", name],
        text=True,
    )
    match = re.search(r"VM ID:\s*(\d+)", out)
    if match:
        vm_id = match.group(1)
        subprocess.run(
            ["onevm", "update", vm_id, "--append", "AUTOSCALED=YES"],
            check=False,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        print(f"scaled out: {name} (VM {vm_id})", flush=True)


def scale_in():
    autoscaled = [r for r in web_vms() if (r.get("NAME") or "").startswith("autoscale-")]
    if not autoscaled:
        return
    victim = max(autoscaled, key=lambda r: int(r["ID"]))
    subprocess.run(["onevm", "terminate", "--hard", victim["ID"]], check=False)
    print(f"scaled in: VM {victim['ID']} {victim['NAME']}", flush=True)


def main():
    high_count = 0
    low_count = 0
    last_action = 0.0

    while True:
        try:
            max_cpu, avg_cpu = prom_cpu()
            vms = web_vms()
            print(
                f"max_cpu={max_cpu} avg_cpu={avg_cpu} vms={len(vms)} "
                f"high={high_count} low={low_count}",
                flush=True,
            )

            if max_cpu is not None:
                if max_cpu >= HIGH:
                    high_count += 1
                    low_count = 0
                elif avg_cpu is not None and avg_cpu <= LOW:
                    low_count += 1
                    high_count = 0
                else:
                    high_count = 0
                    low_count = 0

                now = time.time()
                if (
                    high_count >= CONSEC
                    and len(vms) < MAX_VMS
                    and now - last_action >= COOLDOWN
                ):
                    scale_out()
                    last_action = now
                    high_count = 0
                elif (
                    low_count >= CONSEC
                    and len(vms) > MIN_VMS
                    and now - last_action >= COOLDOWN
                ):
                    scale_in()
                    last_action = now
                    low_count = 0
        except Exception as exc:
            print(f"error: {exc}", flush=True)

        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
