# Design notes

## Logical topology

The prototype contains two S dies and two X dies connected as a full `K2,2`.
S dies terminate external ports, classify packets, assign sequence numbers,
and spray complete packets across X0/X1. X dies provide the shared switching
buffer and schedule packets toward the destination S. The destination S
reorders packets before output scheduling.

## Buffer organization

The presentation figure in `docs/assets/architecture.png` captures the module
graph; some labels in it come from an earlier baseline. The values below are
the released RTL configuration and take precedence over image annotations.

| Location | Organization | Capacity | Purpose |
|---|---|---:|---|
| Quad124 RX CDC | per external port | 4 x 128 KiB | atomic frame admission and clock crossing |
| S ingress QMU | two input FIFOs per S | 2 x 48 KiB | ingress elasticity and packet-head availability |
| S-X TX FIFO | per X path | 2 x 32 KiB per S | decouple DRR/credit decisions from the serializer |
| X link RX stage | per source S | 2 x 4 KiB per X | complete-frame staging before shared admission |
| X shared store | 16 logical VoQs sharing cells | 1 MiB per X | absorb skew and permit dynamic buffer borrowing |
| X output TX FIFO | per destination S | 2 x 16 KiB per X | overlap current transmission and next scheduling |
| S X-S RX stage | per incoming X | 2 x 4 KiB per S | complete-frame staging before reorder |
| S reorder store | 8 contexts sharing cells | 512 KiB per S | absorb X0/X1 path skew and sequence holes |
| S shared OQ | 2 ports x 2 CoS | 128 KiB per S | output queueing and CoS arbitration |
| S line TX FIFO | per external port | 2 x 16 KiB per S | isolate the scheduler from line serialization |

These are prototype values, not claimed ASIC-optimal sizes. The third roadmap
item is to replace conservative depths with values derived from measured
credit RTT, worst scheduler service gap, CDC drift, and path-delay skew.

## Shared VoQs

An X die exposes 16 logical VoQs indexed by source S, destination S/output,
and CoS. A VoQ owns queue metadata and linked cell descriptors, not a fixed
private memory partition. All 16 queues borrow cells from the same 1 MiB pool.
This preserves isolation in scheduling while allowing buffer capacity to move
to the currently active traffic pattern.

## Flow control

Data admission consumes credits in 160-byte units. A receiver returns
cumulative ACKs after a threshold or timeout; duplicate ACKs are idempotent.
The validated build uses 640 credits, or 100 KiB, per path. ACKs and pause/
resume messages share the physical fabric but do not consume the data credit
whose return they carry.

## Scheduling and ordering

- S-side byte DRR selects X0/X1 only at packet boundaries.
- X-side ESC is work-conserving and schedules two CoS classes.
- Next-packet prefetch overlaps the next shared-buffer read with the current
  packet's link transmission.
- Reorder state is maintained per context. Only the expected sequence can be
  released to the output queue; later packets wait until the gap closes.

## 25G speedup option

The experimental build keeps Quad124 at 4x10G and changes Quad126/Quad224 to
4x25G MAC/PCS. It also replaces the original 32-byte private fabric header
with an 8-byte compact header. The goal is a physical 2.5x internal speedup,
not a simulated rate model. This option has passed codec/CDC simulation and
RTL synthesis checks but is not yet reported as hardware-accepted.
