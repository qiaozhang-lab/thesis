# Hardware/Core/Architecture

- - -
# Table of Contents
- [Hardware/Core/Architecture](#hardwarecorearchitecture)
- [Table of Contents](#table-of-contents)
- [Accelerator Core Architecture](#accelerator-core-architecture)
  - [1. Decoupled Access-Execute (DAE)](#1-decoupled-access-execute-dae)
  - [2. Memory Tiering](#2-memory-tiering)
  - [3. Dataflow Path](#3-dataflow-path)

- - -
# Accelerator Core Architecture

The architecture follows a hierarchical design to maximize throughput and minimize stalls.

## 1. Decoupled Access-Execute (DAE)
The core separates data management from arithmetic logic:
- **Access:** The CSU AGUs and the Memory Subsystem work together to pre-fetch data from L2 to L1.
- **Execute:** The Systolic Array consumes the L1 wavefront and produces partial sums.
- **Normalization:** The Egress pipeline reassembles results into spatial maps while the compute core begins the next tile.

## 2. Memory Tiering
- **L2 (Global Buffer):** Acts as a staging area. Double-buffering allows the system DMA to load "Tile N+1" while the core processes "Tile N".
- **L1 (Local Buffer):** Specialized logic (Shift registers and Skew engines) that transforms flat memory vectors into the diagonal temporal wavefront required by the systolic grid.

## 3. Dataflow Path
1. **Ingress:** External DMA fills L2 SRAM clusters with IFMaps, Weights, and Biases.
2. **Compute:** The CSU triggers the FSM, which streams data through the L1 skew engines into the 16x16 PE array.
3. **Post-Process:** Results pass through the PPU for Scaling and ReLU.
4. **Egress:** Finalized results are stored in the OFMap scratchpad, pooled (optional), and written back to DRAM via the Egress DMA port.
