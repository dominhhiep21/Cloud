#!/usr/bin/env python3
"""Mô phỏng logic quyết định scale out/in mà không cần OpenNebula.

Dùng để kiểm tra ngưỡng, cooldown và số lần liên tiếp trước khi demo thật.
"""
from __future__ import annotations

import argparse


def simulate(cpus: list[float], high: float, low: float, min_vms: int, max_vms: int,
             consec: int, cooldown_ticks: int, interval: int) -> None:
    vms = min_vms
    high_count = 0
    low_count = 0
    last_action = -10**9

    for tick, cpu in enumerate(cpus):
        if cpu >= high:
            high_count += 1
            low_count = 0
        elif cpu <= low:
            low_count += 1
            high_count = 0
        else:
            high_count = 0
            low_count = 0

        action = None
        if high_count >= consec and vms < max_vms and tick - last_action >= cooldown_ticks:
            vms += 1
            action = "SCALE OUT"
            last_action = tick
            high_count = 0
        elif low_count >= consec and vms > min_vms and tick - last_action >= cooldown_ticks:
            vms -= 1
            action = "SCALE IN"
            last_action = tick
            low_count = 0

        print(
            f"t={tick * interval:>4}s cpu={cpu:>5.1f}% vms={vms} "
            f"high={high_count} low={low_count}" + (f" -> {action}" if action else "")
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--cpu", default="10,20,85,88,92,95,70,40,15,10,8")
    parser.add_argument("--high", type=float, default=80)
    parser.add_argument("--low", type=float, default=20)
    parser.add_argument("--min", type=int, default=1)
    parser.add_argument("--max", type=int, default=2)
    parser.add_argument("--consec", type=int, default=3)
    parser.add_argument("--cooldown", type=int, default=4, help="số tick cooldown")
    parser.add_argument("--interval", type=int, default=15, help="giây mỗi tick")
    args = parser.parse_args()

    cpus = [float(x) for x in args.cpu.split(",") if x.strip()]
    simulate(cpus, args.high, args.low, args.min, args.max,
             args.consec, args.cooldown, args.interval)


if __name__ == "__main__":
    main()
