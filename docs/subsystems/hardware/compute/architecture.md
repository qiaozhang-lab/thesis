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
- [16x16 Heterogeneous Systolic Array Top Micro-Architecture Detail](#16x16-heterogeneous-systolic-array-top-micro-architecture-detail)
  - [1. Heterogeneous PE Placement](#1-heterogeneous-pe-placement)
  - [2. Glitch-Free Clock Gating](#2-glitch-free-clock-gating)
  - [3. Network-on-Chip (NoC) Interconnects](#3-network-on-chip-noc-interconnects)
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
  - [1. Serial Bias Preloading FSM](#1-serial-bias-preloading-fsm)
  - [2. Staggered Systolic Draining Engine](#2-staggered-systolic-draining-engine)
  - [3. The Forward-Backward Pipeline](#3-the-forward-backward-pipeline)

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
# 16x16 Heterogeneous Systolic Array Top Micro-Architecture Detail

## 1. Heterogeneous PE Placement
In traditional systolic arrays, computing an FC layer (where $1 \times N$ vector multiplies an $N \times M$ matrix) on a 2D mesh leads to complex data repetition and poor utilization.
* **Col 0 (`fc_pe`)**: Replaces standard systolic propagation with a combinational `broadcast_feature_i` bus. All 16 PEs in Column 0 multiply different weights against the *same* feature concurrently.
* **Col 1~15 (`conv_pe`)**: Standard systolic cells. During CONV mode, they receive inputs from the PE to their North and West.

## 2. Glitch-Free Clock Gating
Dynamic power is heavily optimized using a custom Integrated Clock Gating (ICG) latch:
```systemverilog
assign clk_en = (~fc_mode_i) | drain_en_i[15];
always_latch begin
    if (!clk_i) clk_en_latch <= clk_en;
end
assign clk_gated_cols = clk_i & clk_en_latch;
```
* **Why latch-based?**: The `always_latch` triggered on `!clk_i` perfectly mimics standard ASIC ICG cells, ensuring that the clock enable signal only changes when the clock is low, completely preventing clock glitches.
* **Wake-up Condition**: The gated clock wakes up either during CONV mode (`~fc_mode_i`) OR if draining is triggered (`drain_en_i[15]`).
## 3. Network-on-Chip (NoC) Interconnects
The array is wired using SystemVerilog Interfaces (stream_if):
* `h_inter`: 16 rows $×$ 17 boundaries (16 PEs + 1 exit). Maps horizontal weight propagation.
* `v_inter`: 17 boundaries $×$ 16 cols. Maps vertical IFMap propagation.
This strict valid/ready wrapping ensures that localized stalls (e.g., an output buffer filling up) propagate upstream gracefully, pausing only the affected wavefronts without global data loss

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

## 1. Serial Bias Preloading FSM
Traditional systolic arrays route a massive 32-bit bus to every column for bias loading, causing severe routing congestion.
* This module takes a parallel array of 16 biases (`bias_i`).
* When `preload_i` asserts, it latches the entire array into `bias_shift_reg`.
* An internal 5-bit counter (`preload_cnt`) counts down from 15 to 0, injecting `bias[15]` through `bias[0]` sequentially into `bias_serial_in`.
* After exactly 16 cycles, the biases have shifted down the array's vertical daisy-chain, perfectly placing Bias $r$ into Row $r$.

## 2. Staggered Systolic Draining Engine
Because the systolic array computes diagonally, Column 0 finishes its computation before Column 1.
* If we asserted a global `drain_en`, Column 15 would start draining before its final MAC had even fired!
* The `compute_top` uses a shift register (`drain_en_sys[ARRAY_W-1:0]`) to propagate the user's `drain_en_i` signal.
* Column $j$ receives its drain enable $j$ cycles after Column 0. This perfectly tracks the diagonal wavefront, safely extracting data as soon as it is mathematically complete.

## 3. The Forward-Backward Pipeline
1. **Forward Pass**: Data enters via `din_west` and `din_north` (from L1 Memory) and ripples diagonally through `systolic_top`.
2. **Backward Pass**: Data exits the bottom of the array via `array_drain_out`.
3. **Post-Processing**: The 32-bit data immediately enters 16 parallel `post_process` units.
4. **Alignment**: The quantized 8-bit data enters the `deskew_fifo` to be flattened. The staggered `drain_en_sys` is elegantly repurposed as the `deskew_valid_in` strobe.
5. **Pooling**: The flattened 1D vector enters `streaming_pool`, emerging as `final_data_o`.
