#!/usr/bin/env python3
"""Import required Vivado-generated support RTL without redistributing it."""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path


FILENAME = "eth10g_lane0_axi4_lite_user_if.v"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--source",
        type=Path,
        required=True,
        help="Vivado-generated example-design directory or the support file itself",
    )
    args = parser.parse_args()

    source = args.source.expanduser().resolve()
    if source.is_file():
        matches = [source] if source.name == FILENAME else []
    elif source.is_dir():
        matches = sorted(source.rglob(FILENAME))
    else:
        raise SystemExit(f"source does not exist: {source}")

    if not matches:
        raise SystemExit(f"could not find {FILENAME} below {source}")
    if len(matches) > 1:
        listing = "\n".join(f"  - {path}" for path in matches)
        raise SystemExit(
            "multiple matches found; pass the desired file directly:\n" + listing
        )

    project = Path(__file__).resolve().parents[1]
    destination = project / "third_party" / "xilinx" / FILENAME
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(matches[0], destination)
    print(f"imported {matches[0]} -> {destination}")
    print("This generated file is intentionally ignored by Git.")


if __name__ == "__main__":
    main()
