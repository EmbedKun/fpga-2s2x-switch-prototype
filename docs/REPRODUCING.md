# Reproducing the prototype

## 1. Prerequisites

- AMD/Xilinx Vivado 2020.2
- Device support for `xcvu29p-fsga2577-2L-e`
- `ethernet_1_10_25g` IP v2.6 (evaluation or production license)
- FIFO Generator IP v13.2
- Python 3.10+, NumPy, and Matplotlib for figures
- The project VU29P carrier or constraints ported to your board

The public repository does not include generated IP, DCPs, bitstreams, or
Xilinx example-design source.

## 2. Run the self-contained RTL tests

```bash
vivado -mode batch -source scripts/sim_stage1_nonblocking_compact.tcl
vivado -mode batch -source scripts/sim_fabric_axis64_link.tcl
```

The first command runs the 4x10G end-to-end testbench. The second validates
the 8-byte compact header and 64-bit AXI CDC path used by the 25G option.

## 3. Generate hardware IP

```bash
vivado -mode batch -source scripts/create_single_board_ips.tcl
vivado -mode batch -source scripts/create_fifo_compat_ips.tcl
```

In Vivado, open/generate the example design for `pcs10g_ext_quad124`. Locate
`eth10g_lane0_axi4_lite_user_if.v`, then import it without committing it:

```bash
python scripts/import_xilinx_support.py --source /path/to/example-design
```

The helper copies the first unambiguous match to `third_party/xilinx/`, which
is ignored by Git. This preserves a reproducible local build without
redistributing AMD/Xilinx proprietary example code.

## 4. Build the validated 10G-fabric image

```bash
vivado -mode batch -source scripts/build_single_board_physical.tcl \
  -tclargs impl 1 build_v49c 0
```

Arguments are `mode`, `enable_ila`, `output_directory`, and `speedup25`.
The build refuses to write a bitstream unless routed setup and hold slack are
non-negative. It also checks that exactly 12 GT channels resolve to Quad124,
Quad126, and Quad224.

Expected output files:

```text
build_v49c/stage1_single_board_physical.bit
build_v49c/stage1_single_board_physical.ltx
build_v49c/timing_summary.rpt
build_v49c/utilization.rpt
```

## 5. Build the experimental 25G-fabric image

```bash
vivado -mode batch -source scripts/create_internal_25g_ips.tcl
vivado -mode batch -source scripts/create_fifo25_compat_ips.tcl
vivado -mode batch -source scripts/build_single_board_physical.tcl \
  -tclargs impl 1 build_speedup25g 1
```

Do not interpret a successful synthesis as hardware acceptance. Check timing,
program the device, verify all 12 GT lanes, and execute the traffic acceptance
suite below.

## 6. Hardware acceptance

1. Connect ALPS P9-P12 to Quad124 through a 40G-to-4x10G AOC.
2. Connect Quad126 lane-for-lane to Quad224 with a full-duplex four-lane cable.
3. Confirm GT lock, block lock, and 10G full-duplex link on all external ports.
4. Send deterministic 1514-byte frames on all four ports simultaneously.
5. Capture returned frames and compare count, sequence, and payload.
6. Record per-port and aggregate L1 rate, frame deltas, CRC/RX error deltas,
   credit stalls, buffer high-water marks, and reorder-hole age.

Strict pass criteria are: output follows accepted input linearly up to 40G,
frame deficit is zero, payload mismatch is zero, CRC/RX error increment is
zero, and no output remains permanently paused.

## 7. Recreate figures

```bash
python -m pip install -r requirements.txt
python scripts/plot_results.py
```

The script reads only checked-in CSVs and writes PNG/PDF files under
`results/v49c/figures/generated/`.
