# Roadmap

1. **Full 40G external load**
   - Configure continuous replay or traffic generation at approximately
     10 Gb/s L1 on each of P9-P12.
   - Run long-duration sequence/payload checks and eliminate the residual
     hardware frame deficit.

2. **Physical internal speedup**
   - Close timing and generate the 4x25G Quad126-Quad224 bitstream.
   - Verify that data, the 8-byte fabric header, CBFC ACKs, and pause/resume
     traffic coexist without reducing 4x10G external forwarding capacity.

3. **Buffer right-sizing and broader cases**
   - Derive CDC, QMU, shared-pool, reorder, OQ, and TX depths from measured
     high-water marks, credit RTT, scheduler gaps, and path skew.
   - Add minimum-frame, mixed-size, incast, microburst, asymmetric, and CoS
     tests before claiming a production-ready architecture.
