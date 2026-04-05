# Hardware/Compute/Architecture

---
# Table of Contents
- [Hardware/Compute/Architecture](#hardwarecomputearchitecture)
- [Table of Contents](#table-of-contents)
- [Systolic PE Micro-Architecture Detail](#systolic-pe-micro-architecture-detail)
  - [1. PE Dataflow \& Synchronization](#1-pe-dataflow--synchronization)
  - [2. The Vertical Accumulator Daisy-Chain](#2-the-vertical-accumulator-daisy-chain)
  - [3. High-Speed Multiplier Architecture](#3-high-speed-multiplier-architecture)
- [Heterogeneous Micro-Architecture Detail](#heterogeneous-micro-architecture-detail)
  - [1. Dual-Mode Datapath Routing](#1-dual-mode-datapath-routing)
  - [2. Deadlock Prevention \& Handshake Masking](#2-deadlock-prevention--handshake-masking)
  - [3. Power Isolation](#3-power-isolation)
- [Systolic Array Architecture](#systolic-array-architecture)
  - [1. Heterogeneous Organization](#1-heterogeneous-organization)
  - [2. Power-Saving Clock Gating](#2-power-saving-clock-gating)
  - [3. Dataflow \& Draining](#3-dataflow--draining)
- [De-skew FIFOs Micro-Architecture Detail](#de-skew-fifos-micro-architecture-detail)
  - [1. Static Shift Register Chains](#1-static-shift-register-chains)
  - [2. Valid Signal Consolidation](#2-valid-signal-consolidation)
  - [3. Power Considerations](#3-power-considerations)
- [Post-Processing \& Streaming Pooling Engine Micro-Architecture Detail](#post-processing--streaming-pooling-engine-micro-architecture-detail)
  - [1. Post-Processing Pipeline](#1-post-processing-pipeline)
  - [2. Streaming Pooling (SPE)](#2-streaming-pooling-spe)
    - [Stage 1: Horizontal Pooling (Intra-row)](#stage-1-horizontal-pooling-intra-row)
    - [Stage 2: Line Buffer \& FSM](#stage-2-line-buffer--fsm)
    - [Stage 3: Vertical Pooling (Inter-row)](#stage-3-vertical-pooling-inter-row)
    - [Stage 4: Output Packing](#stage-4-output-packing)
- [Compute Subsystem Top Micro-Architecture Detail](#compute-subsystem-top-micro-architecture-detail)
  - [1. Serial Bias Engine](#1-serial-bias-engine)
  - [2. Systolic Core](#2-systolic-core)
  - [3. Post-Processing Pipeline (PPU)](#3-post-processing-pipeline-ppu)
  - [4. Deskewing Logic](#4-deskewing-logic)

---
# Systolic PE Micro-Architecture Detail

## 1. PE Dataflow & Synchronization
In a systolic array, data flows like a wave. The `conv_pe` ensures that waves do not tear or misalign:
* **West-to-East (Row Data)**: Receives an operand from the West, uses it for computation, and registers it to be passed East on the next cycle.
* **North-to-South (Column Data)**: Receives an operand from the North, uses it for computation, and registers it to pass South on the next cycle.
* **Join Logic (`fire`)**: The MAC operation and data forwarding only proceed if *both* operands arrive concurrently. If one arrives early, the `ready` signal backpressures the fast stream until the slow stream catches up.

## 2. The Vertical Accumulator Daisy-Chain
Instead of routing a dedicated bus for Biases and a separate bus for Output Features, the PE uses a single 32-bit vertical chain (`drain_in_i` -> `acc_val` -> `drain_out_o`):
* **Phase 1 (Preload)**: The L1 Bias Buffer pushes a bias value down the column. `preload_i` is asserted, loading the bias into `acc_val`.
* **Phase 2 (Compute)**: `acc_val` accumulates the `product` of the streaming inputs.
* **Phase 3 (Drain)**: The final result is shifted down to the L1 Output Buffer. `drain_en_i` shifts the accumulated values column-by-column like a massive vertical shift register.

## 3. High-Speed Multiplier Architecture
To meet aggressive clock frequency targets, the multiplier avoids naive synthesis inferrence:
1. **Booth Encoder**: Inspects the multiplier in overlapping 3-bit windows (Radix-4) to halve the number of partial products from 8 to 4.
2. **Wallace Tree**: Uses a tree of Full Adders and Half Adders to compress the 4 partial products down to just 2 vectors (Sum and Carry) without propagating any carries horizontally.
3. **CLA16**: A 2-stage Carry-Lookahead Adder (composed of four 4-bit CLAs) adds the final Sum and Carry vectors with $O(\log N)$ gate delay.

---
# Heterogeneous Micro-Architecture Detail

## 1. Dual-Mode Datapath Routing
The multiplier's multiplicand (input feature) is multiplexed based on the current execution mode:
```systemverilog
.multiplicand_i (fc_mode_i ? broadcast_feature : din_north.data)
```
In FC layers, a single input vector is multiplied by a matrix of weights. The broadcast_feature bus allows all PEs in Column 0 to receive the exact same input activation on the exact same clock cycle, drastically improving FC layer utilization and reducing latency.
## 2. Deadlock Prevention & Handshake Masking
In FC mode, only Column 0 performs computation; Columns 1 through N are typically clock-gated or left idle to save power.
* If Column 1 is idle, its `ready` signal might be tied to 0.
* Standard systolic arrays would see this `ready == 0` and stall the entire pipeline indefinitely.
* The `fc_pe` solves this by introducing **Masked Handshakes**:
```systemverilog
assign east_ready_masked  = fc_mode_i ? 1'b1 : dout_east.ready;
assign south_ready_masked = fc_mode_i ? 1'b1 : dout_south.ready;
assign north_valid_masked = fc_mode_i ? 1'b1 : din_north.valid;
```
This tricks the `fire` logic into believing the downstream path is always clear, allowing Column 0 to compute at maximum throughput.
## 3. Power Isolation
In FC mode, the `fc_pe` stops registering and forwarding data. `row_valid_reg` and `col_valid_reg` are forced to 0. This guarantees that `dout_east` and `dout_south` remain entirely static, preventing any combinatorial logic downstream from consuming dynamic switching power.

---
# Systolic Array Architecture

The `systolic_top` module serves as the computational core of the accelerator. Its architecture is defined by three primary mechanisms:

## 1. Heterogeneous Organization
To minimize area and power, the array is split:
- **FC-Capable Column (Col 0):** Contains logic to accept a `broadcast_feature_i`. In Fully-Connected mode, this allows a single feature to be shared across the entire height of the first column, maximizing weight reuse.
- **CONV-Optimized Columns (Col 1-15):** These PEs lack the broadcast mux logic, reducing the per-PE area footprint.

## 2. Power-Saving Clock Gating
The design incorporates integrated clock gating (ICG) logic. When `fc_mode_i` is active, columns 1-15 are logically disabled unless a "draining" operation is required. This significantly reduces dynamic power consumption when the array is performing narrow vector operations.

## 3. Dataflow & Draining
- **Input Flow:** IFMaps enter from the West boundary; Weights enter from the North boundary.
- **Vertical Draining:** Accumulation results are not shifted out horizontally. Instead, a vertical daisy-chain allows results to be "drained" from the bottom of each column.
- **Bias Injection:** The same daisy-chain is used to inject serial bias values from the North boundary down through the array.

---
# De-skew FIFOs Micro-Architecture Detail

## 1. Static Shift Register Chains
Unlike traditional Elastic FIFOs (which use Read/Write pointers and RAMs), the De-skew FIFO is built entirely out of **Shift Registers (Flip-Flops)**.
* Why? The delay depth is statically known and never changes dynamically.
* `generate` blocks dynamically create a shift register of depth `DELAY_DEPTH` for each column during synthesis.

## 2. Valid Signal Consolidation
At the input (`din_valid_i`), every column has its own `valid` signal because data arrives at different times.
At the output, because the inverse delay matrix perfectly synchronizes all columns, we no longer need 16 separate valid signals.
* **Optimization**: The module simply passes the `valid` signal of the last column (`j = ARRAY_W - 1` which has 0 delay) and promotes it to act as the global `dout_valid_o`.

## 3. Power Considerations
The shift registers only shift when enabled by their respective column's input valid (`din_valid_i[j]`). If no data is emerging from the systolic array, the shift registers freeze, saving dynamic clock-tree power.

---
# Post-Processing & Streaming Pooling Engine Micro-Architecture Detail

## 1. Post-Processing Pipeline
The `post_process.sv` module is a purely combinational wrapper. For a 16-wide array, 16 of these modules are instantiated in parallel.
1. **ReLU Stage**: `$signed(acc) < 0 ? 0 : acc`.
2. **Scale Stage**: `$signed(relu_result) >>> shift_num_i`. Converts INT32 $\rightarrow$ INT8 based on the quantization profile of the specific neural network layer.

## 2. Streaming Pooling (SPE)
The `streaming_pool.sv` operates sequentially on the 1D vectors arriving from the De-skew FIFO.

### Stage 1: Horizontal Pooling (Intra-row)
* Reduces a 16-element vector into an 8-element vector combinationally.
* Pixels $2i$ and $2i+1$ are compared (Max) or added and right-shifted by 1 (Avg).

### Stage 2: Line Buffer & FSM
To pool vertically (2x2), the hardware must remember the previous row.
* **EVEN Rows**: The horizontal pool result is saved into the `line_buffer` register. No valid output is generated (`valid_o = 0`).
* **ODD Rows**: The horizontal pool result bypasses the line buffer and moves directly to Stage 3.

### Stage 3: Vertical Pooling (Inter-row)
* The ODD row (current horizontal pool) is compared/added against the EVEN row (stored in the `line_buffer`).
* The final 2x2 pooled result is generated and `valid_o` is asserted.

### Stage 4: Output Packing
* The 8 pooled pixels are packed into the **lower half** of the 16-wide output bus (`data_o[0:7]`).
* The upper half (`data_o[8:15]`) is explicitly zero-padded to maintain a clean data bus.

---
# Compute Subsystem Top Micro-Architecture Detail

`compute_top.sv` serves as the primary computational wrapper, orchestrating the data movement between the raw systolic grid and the system-level interfaces.

## 1. Serial Bias Engine
This unit converts a parallel 16-entry bias vector into a serial stream for the systolic array's vertical daisy chain. It uses a 5-bit counter to manage the 16-cycle injection window, ensuring precise placement of biases into PE local registers.

## 2. Systolic Core
The core is the `systolic_top` module. It performs the $16 \times 16$ Matrix-Matrix or Vector-Matrix multiplication. It receives staggered inputs and produces staggered outputs.

## 3. Post-Processing Pipeline (PPU)
Each column output is followed by a PPU instance. This stage performs:
- **ReLU:** Clamping negative values to zero (if `has_relu_i` is set).
- **Scaling:** Arithmetic right shift to handle fixed-point precision.
- **Quantization:** Narrowing the 32-bit accumulator down to the 8-bit system word size.

## 4. Deskewing Logic
The "systolic skew" is a temporal artifact where data from different columns is offset in time. The `deskew_fifo` uses variable-depth buffers to delay Column 0 by 15 cycles, Column 1 by 14 cycles, etc., resulting in a perfectly aligned 16-word horizontal vector at the output.
