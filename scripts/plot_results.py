#!/usr/bin/env python3
"""Regenerate the public v49c figures from checked-in CSV evidence."""

from __future__ import annotations

import csv
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "results" / "v49c" / "data"
OUT = ROOT / "results" / "v49c" / "figures" / "generated"


def read_rows(name: str) -> list[dict[str, str]]:
    with (DATA / name).open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def save(fig: plt.Figure, name: str) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    fig.savefig(OUT / f"{name}.png", dpi=220, bbox_inches="tight")
    fig.savefig(OUT / f"{name}.pdf", bbox_inches="tight")
    plt.close(fig)


def aggregate_figure() -> None:
    rows = read_rows("aggregate_validation_summary.csv")[:2]
    labels = ["RTL simulation\n2026-11-28", "Hardware run\n2026-11-25"]
    ingress = [float(row["input_l1_gbps"]) for row in rows]
    returned = [float(row["output_l1_gbps"]) for row in rows]
    x = np.arange(len(labels))

    fig, ax = plt.subplots(figsize=(8.6, 4.8))
    width = 0.32
    a = ax.bar(x - width / 2, ingress, width, label="Input L1", color="#4C78A8")
    b = ax.bar(x + width / 2, returned, width, label="Returned L1", color="#59A14F")
    ax.bar_label(a, fmt="%.3f", padding=3)
    ax.bar_label(b, fmt="%.3f", padding=3)
    ax.set_xticks(x, labels)
    ax.set_ylabel("Aggregate throughput (Gb/s)")
    ax.set_ylim(0, 43)
    ax.grid(axis="y", color="#D9DEE7", linewidth=0.8)
    ax.set_axisbelow(True)
    ax.spines[["top", "right"]].set_visible(False)
    ax.legend(frameon=False, ncol=2, loc="upper center")
    ax.set_title("2S+2X aggregate throughput: simulation and hardware")
    save(fig, "aggregate_throughput")


def per_port_figure() -> None:
    rows = read_rows("prior_hardware_v49c_per_port.csv")
    ports = [row["port"] for row in rows]
    tx = [float(row["tx_rate_l1_gbps"]) for row in rows]
    rx = [float(row["rx_rate_l1_gbps"]) for row in rows]
    x = np.arange(len(ports))

    fig, ax = plt.subplots(figsize=(8.6, 4.8))
    width = 0.34
    a = ax.bar(x - width / 2, tx, width, label="ALPS -> FPGA", color="#4C78A8")
    b = ax.bar(x + width / 2, rx, width, label="FPGA -> ALPS", color="#F28E2B")
    ax.bar_label(a, fmt="%.3f", padding=3)
    ax.bar_label(b, fmt="%.3f", padding=3)
    ax.axhline(10, color="#8C8C8C", linestyle="--", linewidth=1.4, label="10G line rate")
    ax.set_xticks(x, ports)
    ax.set_ylabel("L1 throughput (Gb/s)")
    ax.set_ylim(0, 10.7)
    ax.grid(axis="y", color="#D9DEE7", linewidth=0.8)
    ax.set_axisbelow(True)
    ax.spines[["top", "right"]].set_visible(False)
    ax.legend(frameon=False, ncol=3, loc="upper center")
    ax.set_title("Validated VU29P four-port hardware run")
    save(fig, "per_port_hardware_throughput")


def main() -> None:
    plt.rcParams.update({"font.size": 11, "axes.titleweight": "bold"})
    aggregate_figure()
    per_port_figure()
    print(f"wrote figures to {OUT}")


if __name__ == "__main__":
    main()
