# Contributing

Contributions are welcome through issues and pull requests. Please keep the
following evidence labels explicit in documentation and figures:

- `simulation`: produced by an RTL/testbench run;
- `hardware`: measured on a programmed FPGA and external instrument;
- `planned`: designed but not yet accepted on hardware.

For RTL changes, add or extend a focused testbench and include the exact
Vivado command used. Do not commit generated Xilinx IP, licenses, credentials,
bitstreams, checkpoints, or instrument configuration containing private
addresses. Hardware performance claims must include raw counters, duration,
packet size, L1/L2 rate convention, and loss/error deltas.
