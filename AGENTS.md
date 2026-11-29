# AGENTS.md

## Repository state
- Workspace for the cloud-computing assignment in `Project_details.pdf` (Vietnamese, 2 pages). The PDF is the requirements source of truth; before this file was added, it was the only file in the repo.
- No conventional build/test/lint pipeline exists. The submission repo now has `01_Bao_cao/`, `02_Huong_dan_cai_dat/`, `03_Mo_ta_bo_ma_nguon/`, `04_Ma_nguon/cloudlab/`, `05_Hinh_anh/`, `06_Dang_ky_de_tai/`, and `07_Chay_lai_demo/`; start at root `README.md`. Syntax check: `04_Ma_nguon/cloudlab/scripts/check_all.sh`.
- Extract the brief with `pdftotext -layout Project_details.pdf -` before planning work. The assignment must be proven with a live system demo, not only screenshots or prose.

## Live lab environment (2026-11-29)
- Front-end is an Ubuntu 24.04 Hyper-V VM at `172.19.41.163` (DHCP; verify with `ip a` after reboot). SSH: `ssh -i D:\CloudLab\ssh\cloudlab hiepdm@172.19.41.163`; `hiepdm` has passwordless sudo.
- OpenNebula 6.10 is running: Sunstone `http://172.19.41.163/`, XML-RPC API `http://172.19.41.163:2633/RPC2`. The `oneadmin` password and Grafana password are in `D:\CloudLab\README.md`; do not put credentials in the submitted report.
- Network `vnet` is `172.16.100.0/24`; image IDs: 0 Alpine, 1 Ubuntu 24.04, 2 CirrOS. Template ID 1 (`ubuntu-web`) uses cloud-init to install `nginx` + `prometheus-node-exporter`; base VM ID 4 (`ubuntu-web-2`).
- Monitoring: Prometheus `http://172.19.41.163:9090/`, Grafana `http://172.19.41.163:3000/` (dashboard UID `cloudlab`). `one-discover-targets.timer` regenerates Prometheus targets from OpenNebula every 10s.
- Autoscaler: `one-autoscaler.service` (`/usr/local/bin/one-autoscaler.py`), threshold 80/20, min 1 / max 2 VMs. It scales template 1 via `onetemplate`/`onevm` (OpenNebula API clients). Logs: `sudo journalctl -u one-autoscaler -f`.
- JMeter 5.6.3 and test plan are in `D:\CloudLab`; the runbook is `D:\CloudLab\README.md`. The Windows host cannot reach `172.16.100.x` directly; use the SSH tunnel in the runbook.

## Graded work (30/40/30)
1. **IaaS — 30%.** Open-source IaaS on one laptop, with (a) VMs, (b) a virtual network that lets guests reach the Internet, and (c) both a GUI and an API.
2. **Monitoring — 40%.** Open-source monitoring of those VMs. The agent must be installed automatically when a VM is created (2a), and metrics must reach the monitoring server with no user configuration (2b).
3. **Load and autoscaling — 30%.** A load tool (e.g. JMeter) drives a VM; monitoring shows load and resource use (3a); a controller scales out/in through the IaaS API at configured thresholds, e.g. >=80% CPU adds one VM and <=20% removes one (3b).

## Implementation traps
- 2a/2b rule out SSH-and-install. Put the exporter/agent in the image or inject it with cloud-init/user-data (or the IaaS's contextualization equivalent), with the server address pre-set. Scale-out must reuse that same image, or new VMs will not be monitored.
- Do not satisfy 2b by hand-editing scrape targets or agent configs. A new VM must appear automatically; use file_sd/service discovery/remote_write, Zabbix auto-registration, or equivalent.
- 3b must be unattended and must call the IaaS API. A GUI click or a script that only logs is not enough.
- Use the monitoring system's metric for autoscaling so the graph and the scale event agree; a separate SSH/`top` loop can drift from the dashboard.
- Tag/label autoscaled VMs and delete only those. Never scale in the monitoring server or the original target.
- Set min/max and a cooldown/hysteresis so the demo shows one stable scale event, not flapping. Make thresholds configurable; 80/20 is only an example.
- Run JMeter from the Windows host or a separate VM, not inside the target or IaaS host.
- If cloud-init installs the agent, check `/var/log/cloud-init-output.log`; first-boot failures look like monitoring failures.
- The stated network requirement is guest -> Internet egress. Verify with `curl -I https://example.com` inside a created VM.

## Report and submission
- ~10–15 page report: problem and solution, work split for the 5 members, install/run instructions, references.
- Do not paste source code into the report.
- Cite every reused library or source. Uncited reuse is a 0-point case.
- Submit the program, source code, and report. Late submission loses 1 point/day.
- Keep a runnable demo and a short runbook; screenshots alone are not proof.

## Host constraints (verified 2026-11-29)
- Windows 10 Pro 19045; i5-13420H (8C/12T); 15.7 GB RAM. Free disk: C: 26.9 GB, D: 40 GB (D: is writable).
- The `CloudLab` Hyper-V VM runs with 4GB static RAM and 4 vCPU. An 8GB request failed with `0x800705AA` because the host had only ~5.5GB free; close host apps or free RAM before raising it.
- Hyper-V/WSL2 virtualization is active. WSL2 Ubuntu 22.04 has 7.6 GB RAM but **no `/dev/kvm`** and no `kvm_intel` module.
- Do not try to run a KVM-based IaaS (OpenStack/CloudStack/OpenNebula) inside WSL2 as-is. The practical path is a Hyper-V VM with nested virtualization (power it off, run `Set-VMProcessor -VMName <name> -ExposeVirtualizationExtensions $true`, boot Ubuntu, verify `/dev/kvm`), or bare metal.
- Inside WSL2, `df` shows ~883 GB free and `free` shows 7.6 GB, but those are guest limits. The real limits are the host values above; a large install can fill C:.
- Design for a single-node/all-in-one IaaS; a multi-node control+compute cluster will not fit comfortably in 15.7 GB. Use 1 vCPU/1 GB flavors and small images (e.g. CirrOS/Alpine) for scale-out.
- Put VHDX/ISO/qcow2 files and VM volumes on D:; ~67 GB total free is tight for a full IaaS.
- Docker Desktop is installed but its Linux engine is stopped (`docker info` fails). Vagrant, VirtualBox, Ansible, Terraform, JMeter, OpenStack CLI, and Multipass are not installed. Java 21, Python 3.13, Node 22, and Git are available.
- Implementation language is free per the brief; choose based on the stack and available SDKs.

## Acceptance check
1. Create a VM from the GUI; SSH in and confirm Internet egress.
2. Create a VM through the API/CLI; capture both paths.
3. A freshly created VM appears in monitoring with no manual target/agent edits.
4. JMeter drives CPU above the high threshold; the controller creates one VM through the API, and the graph shows it.
5. Stop the load; CPU falls below the low threshold; the controller deletes one VM.

## Open decisions
- IaaS stack and host model (Hyper-V nested VM vs bare metal); confirm a nested VM counts as "on the laptop" for the demo.
- Monitoring stack and auto-registration mechanism.
- Report language (the brief is Vietnamese; confirm whether the report must be Vietnamese).
- Team roles, work split, deadline, and submission channel.
