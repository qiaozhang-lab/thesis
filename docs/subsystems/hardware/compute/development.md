# Hardware/Compute/Development

---
# Table of Contents
- [Hardware/Compute/Development](#hardwarecomputedevelopment)
- [Table of Contents](#table-of-contents)
- [Systolic PE Developer \& Integrator Guide](#systolic-pe-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls)
    - [1. Combinational Multiplier Timing](#1-combinational-multiplier-timing)
    - [2. Stream Deadlocks (The Join Trap)](#2-stream-deadlocks-the-join-trap)
    - [3. Preload Overwrite](#3-preload-overwrite)
- [Heterogeneous PE Developer \& Integrator Guide](#heterogeneous-pe-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-1)
    - [1. Column 0 Placement Requirement](#1-column-0-placement-requirement)
    - [2. Upstream IFMap Buffer Coordination](#2-upstream-ifmap-buffer-coordination)
    - [3. Drain/Preload Priority](#3-drainpreload-priority)
- [16x16 Heterogeneous Systolic Array Top Developer \& Integrator Guide](#16x16-heterogeneous-systolic-array-top-developer--integrator-guide)
- [16x16 Heterogeneous Systolic Array Top Developer \& Integrator Guide](#16x16-heterogeneous-systolic-array-top-developer--integrator-guide-1)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-2)
    - [1. Clock Gating Wakeup Dependency (`drain_en_i[15]`)](#1-clock-gating-wakeup-dependency-drain_en_i15)
    - [2. Preload/Bias Shifting Timing](#2-preloadbias-shifting-timing)
    - [3. Array Boundary Alignment (Skewing)](#3-array-boundary-alignment-skewing)
    - [4. Do NOT Tie Off Output Readys Unintentionally](#4-do-not-tie-off-output-readys-unintentionally)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap)
- [De-skew FIFOs Developer \& Integrator Guide](#de-skew-fifos-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-3)
    - [1. Overall Pipeline Latency Calculation](#1-overall-pipeline-latency-calculation)
    - [2. Disabling De-Skew in FC Mode](#2-disabling-de-skew-in-fc-mode)
    - [3. Reset Handling During Deep Pipelines](#3-reset-handling-during-deep-pipelines)
- [Post-Processing \& Streaming Pooling Engine Developer \& Integrator Guide](#post-processing--streaming-pooling-engine-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-4)
    - [1. The Output Packing Trap (L2 Memory Addressing)](#1-the-output-packing-trap-l2-memory-addressing)
    - [2. Odd/Even Row Desynchronization](#2-oddeven-row-desynchronization)
    - [3. Average Pooling Precision](#3-average-pooling-precision)
- [Compute Subsystem Top Developer \& Integrator Guide](#compute-subsystem-top-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-5)
    - [1. The "Reverse-Order" Bias Injection Trap](#1-the-reverse-order-bias-injection-trap)
    - [2. Systolic Drain Staggering (Skewing)](#2-systolic-drain-staggering-skewing)
    - [3. PPU Quantization Overflow](#3-ppu-quantization-overflow)
    - [4. Deskew FIFO Synchronization](#4-deskew-fifo-synchronization)
  - [🛠 Integration Notes](#-integration-notes)

---
# Systolic PE Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Combinational Multiplier Timing
**Rule:** The `multiplier` is fully combinational. The critical path runs from `din_west/north` $\rightarrow$ `booth_encoder` $\rightarrow$ `wallace_tree` $\rightarrow$ `cla16` $\rightarrow$ `acc_val` adder.
**Impact:** If you attempt to synthesize this Systolic Array at extremely high clock frequencies (e.g., > 1 GHz on older nodes), this specific path will fail timing. If timing fails, you must pipeline the multiplier by adding a register stage between the Wallace Tree and the CLA16.

### 2. Stream Deadlocks (The Join Trap)
**Rule:** The PE will stall indefinitely if it receives valid data on `din_west` but never receives data on `din_north` (or vice-versa).
**Why:** The line `assign fire = west_fire && north_fire;` enforces strict spatial synchronization. The upstream L1 Memory Buffers (IFMap and Weight) MUST guarantee that wavefronts overlap perfectly in time.

### 3. Preload Overwrite
**Rule:** Never assert `preload_i` or `drain_en_i` while a valid MAC operation is firing.
**Why:** The `always_ff` block prioritizes `preload_i | drain_en_i` over `fire`. If both happen simultaneously, the MAC result is permanently dropped, and the accumulator is overwritten by `drain_in_i`. The Array Controller must ensure Compute and Drain phases are strictly separated in time.

---
# Heterogeneous PE Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Column 0 Placement Requirement
**Rule:** The `fc_pe` module must **only** be instantiated in Column 0 of the PE Array grid.
**Why:** The `broadcast_feature` bus is designed to feed a 1D vector directly into the array. If this PE is placed in interior columns, it disrupts the 2D spatial wavefront timing required for CONV layers and creates routing congestion for the broadcast bus.

### 2. Upstream IFMap Buffer Coordination
**Rule:** During FC mode, the upstream L1 IFMap buffer must NOT push valid data down the `din_north` stream.
**Why:** The `fc_pe` dynamically drives `din_north.ready = 0` during FC mode. If the upstream buffer ignores this `ready` signal and forces data in, it violates AXI-Stream / valid-ready handshake protocols. Ensure the L1 IFMap Buffer is aware of `fc_mode_i`.

### 3. Drain/Preload Priority
**Rule:** As with the standard `conv_pe`, `preload_i` and `drain_en_i` have the highest priority.
**Why:** Asserting either of these signals will immediately overwrite the internal `acc_val`, permanently destroying any MAC result generated in the same clock cycle. Control logic must ensure compute and drain phases are mutually exclusive.

---
# 16x16 Heterogeneous Systolic Array Top Developer & Integrator Guide

# 16x16 Heterogeneous Systolic Array Top Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Clock Gating Wakeup Dependency (`drain_en_i[15]`)
**Rule:** If you need to drain data out of Columns 1-15 while `fc_mode_i` is still HIGH, you **must** assert `drain_en_i[ARRAY_W-1]`.
**Why:** The clock gating logic uses the last bit of the drain enable vector as a proxy to wake up the gated clock (`clk_gated_cols`). If you attempt to drain the array while only asserting lower-indexed bits, Columns 1-14 will remain in sleep mode, and data will fail to shift.
*Best Practice:* Tie all `drain_en_i` bits together as a unified bus driven by the Compute Controller's "Drain State".

### 2. Preload/Bias Shifting Timing
**Rule:** Preloading 16 rows of biases or weights takes exactly **16 clock cycles**.
**Why:** `bias_serial_i` feeds Row 0. To load an entire $16 \times 16$ array where Row $r$ contains its corresponding Bias, the Compute Controller must stream 16 values consecutively while holding `preload_global_i` high. Cycle 1 loads Row 0; Cycle 2 shifts Row 0's content to Row 1 and loads a new value into Row 0.

### 3. Array Boundary Alignment (Skewing)
**Rule:** The inputs to `din_west` and `din_north` **must be skewed** by the upstream L1 Memory buffers.
**Why:** `systolic_top` contains no internal delay-line logic for synchronization. If flat vectors are fed into the West and North edges, the computation wavefronts will collide incorrectly. The array mathematically requires the L1 Buffers to generate a diagonal "staircase" delay (Cycle $T$ for Row 0, Cycle $T+1$ for Row 1, etc.).

### 4. Do NOT Tie Off Output Readys Unintentionally
**Rule:** If you do not intend to consume data from `dout_east` and `dout_south`, you **must** tie `dout_east_ready_i` and `dout_south_ready_i` to `1'b1`.
**Why:** The internal PEs enforce strict Ready/Valid handshaking. If the boundary `ready` signals are floating or `0`, the edge PEs will backpressure their neighbors, leading to a permanent deadlock of the entire $16 \times 16$ grid.

## 🚨 Testbench Indexing Trap

When using `tb_systolic_top.sv` for verification, pay close attention to the **Drain Indexing Logic**:

```systemverilog
for (int r = 0; r < ARRAY_H; r++) begin
    @(negedge clk);
    for (int c = 0; c < ARRAY_W; c++) begin
        captured_matrix[ARRAY_H - 1 - r][c] = drain_out[c];
    end
end
```
**The Logic**: Because data shifts **downward**, the first data to exit the array (at cycle 0 of the drain) is actually from **Row 15** (the bottom row). The last data to exit (at cycle 15) is from **Row 0** (the top row).

The testbench uses `ARRAY_H - 1 - r` to correctly map the time-multiplexed serial stream back into a spatially accurate 2D matrix. If you modify the array height, ensure this loop is updated accordingly.

---
# De-skew FIFOs Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Overall Pipeline Latency Calculation
**Rule:** When calculating the total latency of the AI Accelerator pipeline (from L2 Read to L2 Write), you must account for the De-skew FIFO's latency.
**Impact:** The De-skew FIFO adds exactly `ARRAY_W - 1` cycles of latency (e.g., 15 cycles) to the processing time of the first pixel. Do not poll L2 Memory for results until this pipeline delay has elapsed.

### 2. Disabling De-Skew in FC Mode
**Rule:** Fully Connected (FC) mode does **not** generate skewed outputs (all results emerge from Column 0 directly).
**Impact:** During FC mode, the De-skew module will attempt to delay Column 0's output by 15 cycles. Ensure the downstream L2 Write Controller knows to expect this 15-cycle offset, OR bypass the De-skew FIFO entirely for FC mode outputs using an external multiplexer.

### 3. Reset Handling During Deep Pipelines
**Rule:** The shift registers inside this module contain in-flight data.
**Impact:** If the system is interrupted or abruptly switches layers, the asynchronous reset (`rst_async_n_i`) must be asserted to wipe the shift registers. Otherwise, trailing "ghost" data from the previous computation will emerge 15 cycles into the next layer's execution.

---
# Post-Processing & Streaming Pooling Engine Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Output Packing Trap (L2 Memory Addressing)
**Rule:** When pooling is enabled, the Streaming Pooler outputs most up to 8 pixels, but the physical bus remains 16 pixels wide. The valid data is **always packed into the lower half (`data_o[0:7]`)**.
**Impact:** The downstream L2 Write Controller must check the `pool_en_i` CSR. If pooling is active, the DMA must only write 8 bytes to SRAM instead of 16, and it must adjust its address increment logic accordingly. Writing the full 16-byte bus will corrupt memory with zero-padding.

### 2. Odd/Even Row Desynchronization
**Rule:** The Line Buffer FSM explicitly expects pairs of rows (Even, then Odd).
**Impact:** If a layer computation is aborted, or if the system switches to a new Tile/Layer without resetting the module, the `even_row_reg` might be out of phase. You **must** assert `rst_async_n_i` between distinct feature map tiles to guarantee the FSM starts expecting an EVEN row.

### 3. Average Pooling Precision
**Rule:** The hardware calculates Average Pooling as `(A + B) >>> 1`.
**Impact:** This is a simple truncating division. It does not perform rounding to the nearest integer (e.g., adding a +0.5 bias bit before shifting). Ensure your Neural Network training framework / quantization-aware training (QAT) tool is aware of this exact truncating behavior to prevent slight accuracy degradation in software-to-hardware mapping.

---
# Compute Subsystem Top Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Reverse-Order" Bias Injection Trap
**Rule:** When providing the `bias_i` vector, Index 0 corresponds to Row 0 of the array.
**Why:** The internal FSM injects `bias_i[15]` first and `bias_i[0]` last.
*Reasoning:* Because the bias chain shifts from North to South, the first value injected travels all the way to the bottom (Row 15). To ensure `bias_i[0]` resides in Row 0, it must be the very last value shifted into the array.

### 2. Systolic Drain Staggering (Skewing)
**Rule:** Do NOT attempt to drive `systolic_top.drain_en_i` directly from a flat register.
**Why:** In a systolic array, Column $C$ finishes its computation exactly one cycle after Column $C-1$.
*Implementation:* `compute_top` includes an internal shift register that delays the `drain_en_i` pulse by one cycle per column. This "staircase" enable ensures that each column begins draining exactly when its last partial sum is finalized.

### 3. PPU Quantization Overflow
**Rule:** Ensure `shift_num_i` is configured correctly before asserting `drain_en_i`.
**Why:** The Post-Processing Unit (PPU) is purely combinational. As soon as the 32-bit results exit the array, they are truncated/shifted to 8 bits. If the shift amount is too small, the PPU logic will saturate the output to the maximum signed/unsigned value.

### 4. Deskew FIFO Synchronization
**Rule:** The `final_valid_o` signal only asserts when the **entire 16-word vector** is aligned.
**Why:** Because Column 15 exits the array 15 cycles after Column 0, the internal `deskew_fifo` buffers the early columns. If you are simulating, you will see a latency of at least 16 cycles between the start of draining and the appearance of `final_valid_o`.

## 🛠 Integration Notes
- **Boundary Termination:** The East and South "pass-through" ports of the internal systolic array are tied to `1'b1` (Ready) and left unconnected. If cascading multiple `compute_top` units, these ports must be exposed.
- **Backpressure:** This subsystem assumes the downstream consumer (e.g., L2 OFMap Buffer) is always ready. If the downstream can stall, a FIFO with backpressure logic must be added to `final_data_o`.
