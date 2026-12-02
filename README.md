# FPGA 2S+2X Switch Prototype

[![Vivado](https://img.shields.io/badge/Vivado-2020.2-E34F26)](https://www.amd.com/en/products/software/adaptive-socs-and-fpgas/vivado.html)
[![FPGA](https://img.shields.io/badge/FPGA-Xilinx%20VU29P-2F74C0)](#hardware-mapping)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
[![Status](https://img.shields.io/badge/status-research%20prototype-orange)](#validation-status)

A research FPGA prototype of a **2S+2X wafer-scale switching fabric**. Two
source/edge dies (`S0`, `S1`) and two shared-buffer switch dies (`X0`, `X1`)
form a full-duplex `K2,2` fabric with packet spraying, credit-based flow
control, shared VoQs, two-CoS scheduling, and per-flow reordering.

The validated design maps all four logical dies to one Xilinx VU29P. Quad124
connects four external 10G ports to an ALPS traffic tester, while Quad126 and
Quad224 are connected by a real four-lane optical loop. The S-X fabric is not
replaced by an in-FPGA virtual bypass.

> **Evidence boundary.** RTL simulation reaches 4x10G with all frames
> returned. The latest valid hardware run reaches 36.507 Gb/s input and
> 36.466 Gb/s return, but is not yet strictly lossless. The optional 25G
> internal-speedup build is implemented in source and still awaits complete
> bitstream and hardware acceptance.

## Architecture

![Single-VU29P physical 2S+2X architecture](docs/assets/architecture.png)

The figure is the project-level logical pipeline used in presentations. Some
buffer labels reflect the earlier baseline; the authoritative parameters for
the released RTL are the source parameters and the table in
[docs/DESIGN.md](docs/DESIGN.md).

Packet path:

```text
ALPS P9-P12
  -> Quad124 / 4x10GBASE-R
  -> S ingress QMU
  -> packet-locked DRR spray + CBFC credit check
  -> Quad126 -- physical optical fabric -- Quad224
  -> X shared buffer / 16 VoQs
  -> work-conserving ESC scheduler + next-packet prefetch
  -> destination-S reorder buffer
  -> 2-CoS output scheduler
  -> Quad124
  -> ALPS capture
```

CBFC cumulative ACKs travel in the reverse direction. Pause/resume control is
carried over the same physical fabric. See [docs/DESIGN.md](docs/DESIGN.md)
for the buffer organization and control loops.

## Validation status

| Evidence | Input L1 | Returned L1 | Frames | Result |
|---|---:|---:|---:|---|
| RTL extreme test, 2026-11-28 | 39.870 Gb/s | 39.849 Gb/s | 16,384 / 16,384 | Pass |
| VU29P + ALPS, 2026-11-25 | 36.507 Gb/s | 36.466 Gb/s | 16,374,907 / 16,400,000 | Near line rate; not strictly lossless |

The hardware rate-retention ratio is **99.887%**. All four ports remained up
and the observed CRC/RX error increment was zero. A residual deficit of
25,093 frames remains under investigation, so this repository deliberately
does not claim lossless hardware forwarding yet.

![Validated hardware result](results/v49c/figures/04_v49c_hardware_ppt_summary_cn.png)

![Simulation and hardware evidence](results/v49c/figures/02_simulation_vs_prior_hardware_aggregate.png)

The raw public CSVs and plotting code are under
[`results/v49c`](results/v49c) and [`scripts/plot_results.py`](scripts/plot_results.py).
The routed v49c image met timing at 100 MHz with WNS `+0.047 ns` and WHS
`+0.008 ns`. Device utilization was 191,940 LUTs (11.11%), 131,183 registers
(3.80%), and 1,575 BRAM tiles (58.59%).

## Key mechanisms

- **Packet-locked byte DRR spray:** an S die chooses X0/X1 at packet
  boundaries; a packet never changes path mid-flight.
- **Shared-buffer X dies:** each X owns a 1 MiB cell pool shared by 16 logical
  VoQs rather than statically partitioning memory per queue.
- **ESC + two CoS:** work-conserving scheduling with byte accounting and a
  1:3 service weight.
- **CBFC closed loop:** 160-byte credits, cumulative ACKs, retry protection,
  and 640 credits (100 KiB) per S-X path in the validated configuration.
- **Per-flow ordering:** eight reorder contexts per S absorb path skew before
  packets enter the shared output queues.
- **Physical fabric:** four full-duplex S-X lanes. The validated build uses
  10G/lane; the experimental build raises them to 25G/lane and uses an 8-byte
  compact fabric header.

## Repository layout

```text
rtl/core/       QMU, shared store, schedulers, credit/PFC, S/X pipelines
rtl/fabric/     physical-link wrappers and S/X partitions
rtl/board/      VU29P top level, CDC adapters, PCS/MAC shells
constraints/    pins, clocks, timing exceptions, and floorplan
tb/             codec, flow-control, pipeline, and 4x10G testbenches
scripts/        IP generation, simulation, implementation, and plotting
results/v49c/   selected raw data, reports, and publication-ready figures
docs/           design, reproduction, and hardware notes
```

Generated Vivado projects, XCI products, checkpoints, bitstreams, licenses,
and Xilinx example-design RTL are intentionally not committed.

## Quick start: simulation

Requirements: Vivado 2020.2 and Python 3.10+.

```bash
git clone https://github.com/EmbedKun/fpga-2s2x-switch-prototype.git
cd fpga-2s2x-switch-prototype

# Validated 4x10G logical/physical-boundary stress test
vivado -mode batch -source scripts/sim_stage1_nonblocking_compact.tcl

# 25G compact-header CDC/codec test
vivado -mode batch -source scripts/sim_fabric_axis64_link.tcl

# Recreate the public figures from the checked-in CSVs
python -m pip install -r requirements.txt
python scripts/plot_results.py
```

## Build the VU29P image

The hardware build requires the AMD/Xilinx 10G/25G Ethernet IP and FIFO
Generator available in Vivado 2020.2. Generated IP is governed by AMD/Xilinx
license terms and is not redistributed here.

```bash
# Generate the validated 10G PCS and asynchronous FIFOs
vivado -mode batch -source scripts/create_single_board_ips.tcl
vivado -mode batch -source scripts/create_fifo_compat_ips.tcl

# Import the Vivado-generated AXI-Lite helper from your local example design
python scripts/import_xilinx_support.py --source /path/to/generated/example

# implementation, ILA enabled, output build_v49c, 10G internal fabric
vivado -mode batch -source scripts/build_single_board_physical.tcl \
  -tclargs impl 1 build_v49c 0
```

For the experimental 25G internal fabric:

```bash
vivado -mode batch -source scripts/create_internal_25g_ips.tcl
vivado -mode batch -source scripts/create_fifo25_compat_ips.tcl
vivado -mode batch -source scripts/build_single_board_physical.tcl \
  -tclargs impl 1 build_speedup25g 1
```

Full steps, expected messages, and acceptance criteria are in
[docs/REPRODUCING.md](docs/REPRODUCING.md).

## Hardware mapping

| Interface | Role | GT channels |
|---|---|---|
| Quad124 | ALPS-facing 4x10G | `GTYE4_CHANNEL_X0Y0..3` |
| Quad126 | S-side physical fabric | `GTYE4_CHANNEL_X0Y8..11` |
| Quad224 | X-side physical fabric | `GTYE4_CHANNEL_X1Y0..3` |

Fabric lanes map as `0:S0-X0`, `1:S0-X1`, `2:S1-X0`, `3:S1-X1`.
Pin constraints are specific to the project VU29P carrier board; port them
before targeting a different board.

## Roadmap / TODO

- [ ] **Drive and verify the full external 40G load.** Use continuous replay
  or the tester's traffic-generation mode so P9-P12 each sustain approximately
  10 Gb/s L1, then close the residual frame deficit with long-duration runs.
- [ ] **Complete the internal speedup.** Validate the physical 4x25G S-X
  fabric (2.5x aggregate speedup) so packet headers, ACK/PFC control traffic,
  and temporary path concentration do not consume external forwarding capacity.
- [ ] **Right-size buffers from measurements.** Use high-water marks, measured
  credit RTT, scheduler stalls, and reorder-hole age to reduce CDC/QMU/shared/
  reorder/OQ storage and broaden packet-size, incast, microburst, and CoS tests.

## License and third-party notice

Project-owned source is released under the [MIT License](LICENSE). AMD/Xilinx
generated IP, example-design files, Vivado, and device models are not covered
by this license and must be obtained separately under their own terms. See
[third_party/xilinx/README.md](third_party/xilinx/README.md).

## Citation

If this prototype helps your research, cite the repository metadata in
[`CITATION.cff`](CITATION.cff).

