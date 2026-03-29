# Hardware/Memory/Architecture

---
# Table of  contents
- [Hardware/Memory/Architecture](#hardwarememoryarchitecture)
- [Table of  contents](#table-of--contents)
- [L1 Memory IFMAP Buffer Micro-Architecture Detail](#l1-memory-ifmap-buffer-micro-architecture-detail)
  - [Block Diagram Overview](#block-diagram-overview)
    - [1. FIFO Management \& Backtracking](#1-fifo-management--backtracking)
    - [2. Shift Register FSM (Width Serialization)](#2-shift-register-fsm-width-serialization)
    - [3. Diagonal Skew Engine](#3-diagonal-skew-engine)
- [L1 Memory Bias Buffer Micro-Architecture Detail](#l1-memory-bias-buffer-micro-architecture-detail)
  - [Block Diagram Overview](#block-diagram-overview-1)
    - [1. Unified Vector FIFO](#1-unified-vector-fifo)
    - [2. Secure Write Masking](#2-secure-write-masking)
    - [3. FWFT \& Output Operand Isolation](#3-fwft--output-operand-isolation)
- [L1 Memory Weight Buffer Micro-Architecture Detail](#l1-memory-weight-buffer-micro-architecture-detail)
  - [Block Diagram Overview](#block-diagram-overview-2)
    - [1. FIFO Management Stage](#1-fifo-management-stage)
    - [2. Skew Engine (Wavefront Generator)](#2-skew-engine-wavefront-generator)
    - [3. Operand Isolation](#3-operand-isolation)

---
# L1 Memory IFMAP Buffer Micro-Architecture Detail

## Block Diagram Overview
The `l1memory_ifmap_buffer` consists of three major pipeline stages:
1. **FIFO Management Stage**
2. **Shift Register (FSM) Stage**
3. **Skew Engine Stage**

### 1. FIFO Management & Backtracking
Unlike a standard FIFO, AI sliding windows require reading the same row of data multiple times.
* We maintain three pointers: `wr_ptr` (Write), `rd_ptr` (Read), and `win_start_ptr` (Anchor).
* **Backtracking**: When a $K \times K$ window finishes (`conv_win_has_fed_o` asserts), the hardware naturally slides down one row by rewinding the `rd_ptr` to `win_start_ptr + 1`.
* **Multi-Channel Override**: If `is_multi_input_channels` is asserted, backtracking is bypassed to allow the FIFO to fetch the next channel's data at the exact same spatial coordinate.

### 2. Shift Register FSM (Width Serialization)
L2 provides a wide vector of size `BANK_NUM_W + K_w - 1`. To generate a sliding window:
* **Cycle 0**: The wide vector is parallel-loaded into `sr_chain`.
* **Cycle 1 to $K_w-1$**: The FSM shifts the `sr_chain` left by 1 element per cycle. This pushes a horizontally sliding window into the compute array over time.

### 3. Diagonal Skew Engine
Systolic arrays require spatial data to arrive temporally staggered.
* Column 0 has a 0-cycle delay.
* Column 1 has a 1-cycle delay.
* Column N has an N-cycle delay.
This is implemented using an escalating triangular register array. In FC mode, this entire engine is bypassed and zeroed out.

---
# L1 Memory Bias Buffer Micro-Architecture Detail

## Block Diagram Overview
The `l1memory_bias_buffer` acts as a wide, shallow, zero-latency queue. It is built around three core architectural concepts:

### 1. Unified Vector FIFO
Instead of managing 16 independent FIFOs for 16 channels, this module uses a single unified 2D memory array (`mem[DEPTH][WIDTH]`).
* A single `wr_ptr` and `rd_ptr` manage the entire vector.
* This guarantees that when a bias vector is popped, all 16 channels receive their updated bias values at the exact same clock edge, eliminating the risk of spatial desynchronization in the Systolic Array.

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
# L1 Memory Weight Buffer Micro-Architecture Detail

## Block Diagram Overview
The `l1memory_weight_buffer` is structured into two main pipeline stages:

### 1. FIFO Management Stage
The module uses a standard circular buffer array `mems[DEPTH][WIDTH]`.
* Unlike the IFMap buffer, the Weight buffer does not require backtracking (weights are completely replaced rather than sliding).
* **FIFO Counter (`fifo_cnt`)**: Keeps exact track of the elements inside the FIFO.
* **Throttle Logic**: `almost_full_o` is asserted when `fifo_cnt >= L1_WEIGHT_DEPTH - 2`. This gives the upstream L2 DMA a 2-cycle grace period to stop sending data, accommodating typical AXI/SRAM pipeline delays without overflowing the FIFO.

### 2. Skew Engine (Wavefront Generator)
To synchronize with the IFMap buffer (which requires 1 cycle to load its shift register), the Skew Engine introduces a 1-cycle base latency via the `head_stage` registers.
* **Row 0**: Latency = 1 cycle (`head_data`).
* **Row 1**: Latency = 1 cycle + 1 skew register = 2 cycles.
* **Row N**: Latency = 1 cycle + N skew registers = N+1 cycles.

### 3. Operand Isolation
To optimize for dynamic power, `l1_weight_mask_i` is applied at the entry of the Skew Engine (`head_stage`). If a row is masked out, `0` is latched. Because `0` shifts down the delay line, the entire inactive row of the Systolic Array sees static `0`s, preventing multiplier toggling.
