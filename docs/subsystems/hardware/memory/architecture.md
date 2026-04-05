# Hardware/Memory/Architecture

---
# Table of  contents
- [Hardware/Memory/Architecture](#hardwarememoryarchitecture)
- [Table of  contents](#table-of--contents)
- [L1 IFMap Buffer Architecture](#l1-ifmap-buffer-architecture)
  - [1. Window-Aware Elastic FIFO](#1-window-aware-elastic-fifo)
  - [2. Serializing Shift Register (Sliding Window Engine)](#2-serializing-shift-register-sliding-window-engine)
  - [3. Diagonal Skew Engine](#3-diagonal-skew-engine)
- [L1 Memory Bias Buffer Micro-Architecture Detail](#l1-memory-bias-buffer-micro-architecture-detail)
  - [Block Diagram Overview](#block-diagram-overview)
    - [1. Unified Vector FIFO](#1-unified-vector-fifo)
    - [2. Secure Write Masking](#2-secure-write-masking)
    - [3. FWFT \& Output Operand Isolation](#3-fwft--output-operand-isolation)
- [L1 Weight Buffer Architecture](#l1-weight-buffer-architecture)
  - [1. FWFT FIFO Subsystem](#1-fwft-fifo-subsystem)
  - [2. Diagonal Skew Engine (Wavefront Generator)](#2-diagonal-skew-engine-wavefront-generator)
  - [3. Bypass \& Masking Logic](#3-bypass--masking-logic)
- [L2 Bias Buffer Architecture](#l2-bias-buffer-architecture)
  - [1. Ping-Pong Mechanism](#1-ping-pong-mechanism)
  - [2. Bank Organization](#2-bank-organization)
  - [3. Storage Precision](#3-storage-precision)
- [L2 IFMap Buffer Architecture](#l2-ifmap-buffer-architecture)
  - [1. Ping-Pong SRAM Structure](#1-ping-pong-sram-structure)
  - [2. Operand Isolation \& Power Gating](#2-operand-isolation--power-gating)
  - [3. High-Frequency Pipeline](#3-high-frequency-pipeline)
- [L2 OFMap Buffer Architecture](#l2-ofmap-buffer-architecture)
  - [1. Normalization Functionality](#1-normalization-functionality)
  - [2. Ping-Pong Mechanism](#2-ping-pong-mechanism)
  - [3. Power Isolation](#3-power-isolation)
- [L2 Weight Buffer Architecture](#l2-weight-buffer-architecture)
  - [1. Double Buffering (Ping-Pong)](#1-double-buffering-ping-pong)
  - [2. Row-Level Power Management](#2-row-level-power-management)
  - [3. High-Speed Pipeline](#3-high-speed-pipeline)
- [Memory Subsystem Architecture](#memory-subsystem-architecture)
  - [1. Dataflow Pipeline](#1-dataflow-pipeline)
  - [2. Double-Buffering (Ping-Pong) Strategy](#2-double-buffering-ping-pong-strategy)
  - [3. Wavefront Generation (Diagonal Skew)](#3-wavefront-generation-diagonal-skew)
  - [4. Operand Isolation](#4-operand-isolation)

---
# L1 IFMap Buffer Architecture

The module is organized into three distinct processing stages that operate in a 0-bubble pipeline.

## 1. Window-Aware Elastic FIFO
Unlike a standard FIFO, the IFMap L1 supports **2D Window Backtracking**.
- In CNNs, the sliding window moves horizontally then vertically.
- The `win_start_ptr` serves as a "checkpoint". When a horizontal row of convolution is finished, the `rd_ptr` can jump back to reuse the same data for the next vertical stride, minimizing L2-to-L1 traffic.

## 2. Serializing Shift Register (Sliding Window Engine)
The L2 SRAM provides a wide vector of data (e.g., 16+ pixels).
- **CONV Mode:** The FSM (IDLE/SHIFT) loads the wide vector and shifts it 1-pixel-per-cycle. This creates the temporal "sliding" required for the $K \times K$ kernel logic.
- **FC Mode:** The shifter is bypassed to provide high-bandwidth single-cycle access to specific feature indices.

## 3. Diagonal Skew Engine
Systolic arrays require that the input vector arrive as a diagonal wavefront:
- Column 0 receives data at cycle $T$.
- Column 1 receives data at cycle $T+1$.
- Column $N$ receives data at cycle $T+N$.
This is implemented using a recursive generate loop of registers that create a hardware delay-line, ensuring spatial and temporal alignment of IFMaps and Weights within the PE grid.

---
# L1 Memory Bias Buffer Micro-Architecture Detail

## Block Diagram Overview
The `l1memory_bias_buffer` acts as a wide, shallow, zero-latency queue. It is built around three core architectural concepts:

### 1. Unified Vector FIFO
Instead of managing 16 independent FIFOs for 16 channels, this module uses a single unified 2D memory array (`mem[DEPTH][WIDTH]`).
* A single `wr_ptr` and `rd_ptr` manage the entire vector.
* This guarantees that when a bias vector is popped, all 16 channels receive their updated bias values at the exact same clock edge, eliminating the risk of spatial de-synchronization in the Systolic Array.

### 2. Secure Write Masking
When moving data from L2 to L1, the DMA might fetch a padded block. If a layer only has 10 output channels, channels 10-15 will contain garbage data.
* The hardware evaluates `l2_bias_we_i` bit-by-bit during the `push` operation.
* Masked-out channels securely overwrite the garbage with `0`, ensuring that no leftover/stale data from previous layers pollutes the L1 memory.

### 3. FWFT & Output Operand Isolation
The Read logic is entirely combinational (First-Word Fall-Through), allowing 0-cycle read latency.
To optimize for power:
* The data is gated through an AND-like mask using `preload_mask_i`.
* If a PE (Processing Element) row is disabled for the current computation, its bias is actively driven to `0`. This prevents the highly capacitive MAC trees downstream from toggling unnecessarily.

---
# L1 Weight Buffer Architecture

## 1. FWFT FIFO Subsystem
The buffer core is a multi-bank SRAM array configured as a FIFO.
- **Write Logic:** Accepts a wide vector from L2. Supports partial writes via `l2_weight_we_i`.
- **Read Logic:** The First-Word Fall-Through (FWFT) design uses the `rd_ptr` to combinationally select data. This eliminates the standard 1-cycle delay associated with registered SRAM reads.

## 2. Diagonal Skew Engine (Wavefront Generator)
To satisfy the temporal requirements of a systolic array, the weights must be staggered.
- **Row 0:** 0-cycle delay (Combinational bypass).
- **Row 1:** 1-cycle delay (1-stage Shift Register).
- **Row N:** N-cycle delay (N-stage Shift Register).
This "staircase" delay ensures that as data moves across the array, the weights and activations meet at the correct Processing Element (PE) at the mathematically correct time.

## 3. Bypass & Masking Logic
- **FC Mode:** When `fc_mode_i` is high, all data lanes bypass the delay registers, providing instantaneous broadcast-like delivery.
- **Operand Isolation:** Every output lane includes an AND-gate based mask. If a bank is not selected by the CSU, the data is clamped to zero before entering the high-fanout delivery tree.

- - -
# L2 Bias Buffer Architecture

The module utilizes a symmetric cluster of SRAM banks divided into two logical sets: **Ping** and **Pong**.

## 1. Ping-Pong Mechanism
The hardware implements double-buffering at the bank-cluster level. The `bias_bank_sel_i` signal acts as a mux/demux selector:
- It routes the **DMA Write Port** to the "Inactive" cluster.
- It routes the **AGU Read Port** to the "Active" cluster.
This ensures 100% compute utilization, as the array never stalls to wait for bias loading from external DRAM.

## 2. Bank Organization
There are 16 independent banks, each matching a column of the Systolic Array.
- **DMA Mode:** The DMA specifies a `wr_bank_i` index, allowing it to fill the buffer row-by-row or bank-by-bank.
- **AGU Mode:** The AGU provides a single `rd_addr_i`, which is broadcast to all 16 banks. Each bank returns its local data at that address to form a 16-element bias vector.

## 3. Storage Precision
Unlike IFMaps and Weights (8-bit), Biases are stored at full 32-bit precision (`WORD_W`). This preserves the dynamic range of the accumulation results before they are scaled/quantized in the Post-Processing Unit (PPU).

- - -
# L2 IFMap Buffer Architecture

The L2 IFMap Buffer is designed as a high-throughput, double-buffered memory system that acts as the primary reservoir for activation data.

## 1. Ping-Pong SRAM Structure
The module instantiates two symmetric clusters of SRAM, `ram_a` and `ram_b`.
- Each cluster contains `L2_IFMAP_BANK` independent banks (typically 23 to account for array width and max kernel overlap).
- The `ifmap_sel_i` signal performs a structural swap: one cluster is dedicated to the high-speed compute read-path while the other is serviced by the DMA background loader.

## 2. Operand Isolation & Power Gating
To minimize dynamic power, the module implements **Bank-Level Read Isolation**:
- The read-enable signal for each individual SRAM bank is gated by the `ifmap_col_mask_i`.
- If a PE column in the systolic array is inactive, the corresponding L2 bank does not trigger a read cycle. This prevents unnecessary switching in the memory sense amplifiers and output drivers.

## 3. High-Frequency Pipeline
The output stage is fully registered.
- **Address Latching:** The read address is latched into the SRAM.
- **Data Latching:** The SRAM output is latched before the final cluster mux.
This 1-cycle pipeline stage allows the accelerator to meet timing constraints even when the memory clusters are physically distant from the Processing Elements on the silicon floorplan.

- - -
# L2 OFMap Buffer Architecture

The OFMap buffer is architected as a two-tile spatial memory.

## 1. Normalization Functionality
The systolic array drains data in a sequence that is not naturally aligned with standard memory layouts (Row 15 down to Row 0). This buffer acts as a "Normalization Scratchpad":
- It captures the 16 parallel column results from the array.
- It allows the Address Generation Unit (AGU) to place these results into a 16x16 grid, effectively "descrambling" the systolic output into a standard format for the next network layer.

## 2. Ping-Pong Mechanism
To maintain peak system throughput, the buffer is split into **Tile A** and **Tile B**.
- While the Systolic Array is writing the results of "Task N" into Tile A, the DMA or Pooling engine can simultaneously read the finished results of "Task N-1" from Tile B.
- This effectively hides the latency of moving data back to external DRAM.

## 3. Power Isolation
Each bank within the tiles is equipped with an independent write-enable gated by the `wb_col_mask_i`. This is critical for power management, as it prevents the hardware from performing writes to unused processing elements when the neural network layer dimensions are smaller than the physical array size.

- - -
# L2 Weight Buffer Architecture

The module acts as a synchronized double-buffered bridge for the weight stationary dataflow.

## 1. Double Buffering (Ping-Pong)
The logic implements a structural "cluster swap" using `pingpong_sel_i`:
- **DMA Path:** Targets the cluster currently being filled.
- **Compute Path:** Targets the cluster currently containing valid, pre-loaded weights.
This allows the system to hide the high latency of external DDR/SRAM weight fetches behind the active computation time of the systolic array.

## 2. Row-Level Power Management
The read logic integrates the `row_mask_i` directly into the SRAM read-enable path:
- If a specific row bit in the mask is `0`, the corresponding bank is not read, and the output is clamped to `0`.
- This reduces the switching activity on the long vertical buses feeding the PE array.

## 3. High-Speed Pipeline
To support 1GHz+ clock speeds, the module features a **Synchronous Read Path**:
- `agu_wgt_rd_en_i` triggers an internal SRAM read.
- The resulting data is latched into an output register (`read_logic` block).
- This results in a deterministic 1-cycle latency from Address to Data-Out.

- - -
# Memory Subsystem Architecture

## 1. Dataflow Pipeline
The dataflow through the subsystem is organized as follows:
- **Load Phase:** DMA pushes data into the "Pong" side of L2.
- **Compute Phase:** CSU/AGU reads from the "Ping" side of L2.
- **Transformation Phase:** L1 buffers receive wide vectors and serialize/skew them.
- **Egress Phase:** Data exits as a diagonal wavefront to the Processing Elements.

## 2. Double-Buffering (Ping-Pong) Strategy
Every L2 buffer (IFMap, Weight, Bias, OFMap) supports independent Ping-Pong selection. This allows the hardware to overlap:
- Weights for the *next* layer being loaded.
- IFMaps for the *next* tile being loaded.
- OFMaps for the *previous* tile being drained to DRAM.

## 3. Wavefront Generation (Diagonal Skew)
Systolic Arrays require that input $i$ at Row/Col $n$ is delayed by $n$ cycles relative to Index 0.
- The `memory_top` integrates two skew engines that handle this automatically.
- This decoupling allows the Control Unit to treat the memory as a simple FIFO, while the `memory_top` handles the complex spatial-temporal alignment.

## 4. Operand Isolation
To achieve low-power operation, "Masking" is implemented at every level. If a bank is masked out by the CSU:
- L2 read-enables are suppressed.
- L1 shift-registers are gated.
- Output drivers are clamped to zero.
This multi-stage isolation ensures that inactive PEs receive zero data and zero valid strobes, eliminating unnecessary switching.
