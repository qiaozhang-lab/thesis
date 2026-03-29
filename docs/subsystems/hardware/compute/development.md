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
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-2)
    - [1. Clock Gating Wakeup Dependency (`drain_en_i[15]`)](#1-clock-gating-wakeup-dependency-drain_en_i15)
    - [2. Preload Shifting Timing](#2-preload-shifting-timing)
    - [3. Array Boundary Alignment](#3-array-boundary-alignment)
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
    - [1. `drain_en_i` Pulse Width Requirement](#1-drain_en_i-pulse-width-requirement)
    - [2. Bias Array Indexing Reversal](#2-bias-array-indexing-reversal)
    - [3. Pipeline Latency to `final_valid_o`](#3-pipeline-latency-to-final_valid_o)
  - [🛠️ Step 1: Layer Configuration \& Reset](#️-step-1-layer-configuration--reset)
  - [📥 Step 2: Serial Bias Preloading (Phase: Preload)](#-step-2-serial-bias-preloading-phase-preload)
  - [⚡ Step 3: Execution (Phase: Compute)](#-step-3-execution-phase-compute)
    - [Option A: CONV Mode (`fc_mode_i = 0`)](#option-a-conv-mode-fc_mode_i--0)
    - [Option B: FC Mode (`fc_mode_i = 1`)](#option-b-fc-mode-fc_mode_i--1)
  - [🌊 Step 4: Draining the Array (Phase: Drain)](#-step-4-draining-the-array-phase-drain)
  - [📦 Step 5: Output Harvesting (Phase: Post-Process \& Writeback)](#-step-5-output-harvesting-phase-post-process--writeback)
  - [🚨 Critical Traps summary](#-critical-traps-summary)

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

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Clock Gating Wakeup Dependency (`drain_en_i[15]`)
**Rule:** If you need to drain data out of Columns 1-15 while `fc_mode_i` is still HIGH, you **must** assert `drain_en_i[15]`.
**Why:** The clock gating logic uses `drain_en_i[15]` as a proxy to wake up the gated clock (`clk_gated_cols`). If you try to drain the array using only `drain_en_i[0:14]`, Columns 1-14 will remain asleep and their data will not shift.
*Best Practice:* Tie all `drain_en_i` bits together as a unified 16-bit wide bus driven by the Compute Controller.

### 2. Preload Shifting Timing
**Rule:** Preloading 16 biases takes exactly **16 clock cycles**.
**Why:** `bias_serial_i` feeds the top row (Row 0) of all columns. To load an entire $16 \times 16$ array where Row $r$ contains Bias $r$, the Compute Controller must stream 16 biases consecutively while holding `preload_global_i` high. Cycle 1 loads Row 0. Cycle 2 shifts Row 0 to Row 1, and loads the new Bias to Row 0.

### 3. Array Boundary Alignment
**Rule:** The inputs to `din_west` and `din_north` **must be skewed** by the upstream L1 Memory buffers.
**Why:** The `systolic_top` contains no internal skewing logic. If you feed flat vectors into the West and North edges, the wavefronts will collide incorrectly. The array mathematically depends on the L1 Buffers generating the diagonal staircase delay.

### 4. Do NOT Tie Off Output Readys Unintentionally
**Rule:** If you do not intend to consume the data exiting `dout_east` and `dout_south`, you **must** tie `dout_east_ready_i` and `dout_south_ready_i` to `1'b1`.
**Why:** The PEs enforce strict stream handshaking. If the edge ready signals are left floating or tied to `0`, the edge PEs will stall, which will cause a chain reaction of backpressure that permanently deadlocks the entire 16x16 grid.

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

### 1. `drain_en_i` Pulse Width Requirement
**Rule:** You must hold `drain_en_i` high for **exactly `ARRAY_H` (16) cycles** to fully drain the array.
**Why:** The staggered draining engine (`drain_en_sys`) will handle the diagonal column-to-column delay for you. However, to drain all 16 rows out of a single column, the root `drain_en_i` must be held high for 16 clock cycles. If you pulse it for only 1 cycle, only the bottom row of the array will shift out.

### 2. Bias Array Indexing Reversal
**Rule:** The `preload_cnt` FSM counts *down* from 15 to 0.
**Impact:** `bias_i[15]` is injected into the array first, meaning it will shift all the way to the bottom row (Row 15). `bias_i[0]` is injected last, meaning it stays at the top row (Row 0). Ensure your software compiler maps Biases to the `bias_i` array matching this topological layout.

### 3. Pipeline Latency to `final_valid_o`
When you assert `drain_en_i`, `final_valid_o` will NOT assert immediately.
* **Drain Skew:** Column 15 finishes draining 15 cycles after Column 0.
* **Deskew FIFO:** Adds 15 cycles of inverse delay to Column 0.
* **Pooling (If Enabled):** Requires 2 rows to complete a 2x2 vertical pool.
**Result:** Do not use hardcoded cycle-counters to read `final_data_o`. You must design the L2 Write Controller to strictly obey the `final_valid_o` handshake strobe.

 The `compute_top` module is the master execution engine. Operating it requires orchestrating a strict sequence of events: **Configuration**, **Preloading**, **Execution**, and **Draining**.

Below is the step-by-step operations manual for the top-level FSM or microcontroller driving this IP.

## 🛠️ Step 1: Layer Configuration & Reset
Before starting a new layer or tile, you must configure the static parameters (CSRs) for the Post-Processing Unit (PPU) and the operating mode.

1. Assert `rst_async_n_i` (Low) for at least 2 clock cycles, then release to High.
2. Set the architectural mode:
   * `fc_mode_i = 0` (for 2D Convolution layers)
   * `fc_mode_i = 1` (for 1D Fully Connected layers)
3. Configure the PPU and Pooling Engine:
   * Set `has_relu_i` (1 = Enable, 0 = Bypass).
   * Set `has_scale_i` (1 = Enable Quantization) and `shift_num_i` (e.g., `8` to shift right by 8 bits).
   * Set `pool_en_i` (1 = Enable 2x2 Pooling) and `pool_type_i` (0 = Max, 1 = Avg).

> ⚠️ **Rule:** Do NOT change these CSR signals while a computation or drain is in progress. They must remain stable for the entire tile.

---

## 📥 Step 2: Serial Bias Preloading (Phase: Preload)
The array must be primed with 16 bias values (one for each row) before any Multiply-Accumulate (MAC) operations can occur.

1. Apply the 16 dense biases to the `bias_i[0:15]` array port.
   *(Note: `bias_i[15]` will physically end up in the bottom row, `bias_i[0]` in the top row).*
2. Assert `preload_i` High for **exactly 1 clock cycle**.
3. **WAIT 16 CLOCK CYCLES.**
   * *Hardware Action:* The internal `preload_cnt` FSM takes over. It serializes the 16 biases and shifts them down the 32-bit vertical daisy-chain. You must wait 16 cycles for the biases to fully propagate to all rows.

---

## ⚡ Step 3: Execution (Phase: Compute)
The compute phase differs drastically depending on the selected mode.

### Option A: CONV Mode (`fc_mode_i = 0`)
In CONV mode, data must be fed into the array as a **diagonal skewed wavefront**.
1. The upstream L1 Memory Buffers must provide data to `din_west_data_i` (Weights) and `din_north_data_i` (IFMaps).
2. The `valid_i` signals must be staggered: Row/Col 0 starts on cycle $T$, Row/Col 1 starts on $T+1$, up to Row/Col 15 on $T+15$.
3. The MAC units will automatically accumulate results inside the PEs. The Control FSM must track how many cycles the L1 buffers have been pushing data to know when the sliding window/kernel is mathematically complete.

### Option B: FC Mode (`fc_mode_i = 1`)
In FC mode, the systolic shift is bypassed. Data is fed **flat** (no skew).
1. Provide the input feature to `broadcast_feature_i` (this broadcasts to all 16 rows of Column 0 simultaneously).
2. Provide a flat, unskewed vector of weights to `din_west_data_i`.
3. Assert `din_west_valid_i`.
4. Columns 1–15 are heavily clock-gated and consume almost zero dynamic power during this phase.

---

## 🌊 Step 4: Draining the Array (Phase: Drain)
Once the L1 buffers have finished pushing the required data, the MAC results inside the PEs are complete. You must now extract them.

1. Assert `drain_en_i` High for **exactly 16 clock cycles**, then pull it Low.
   * *Hardware Action:* The internal `drain_en_sys` shift-register takes your 16-cycle pulse and automatically staggers it across the 16 columns.
   * Column 0 starts draining immediately. Column 15 will automatically start draining 15 cycles later. **You do not need to manage the diagonal timing; the hardware does it for you.**
2. Once `drain_en_i` is pulled low, the compute array is ready to accept a new `preload_i` for the next tile.

---

## 📦 Step 5: Output Harvesting (Phase: Post-Process & Writeback)
As the array drains, the results automatically flow through the ReLU, Scale, Deskew, and Pooling modules. Because of the pipeline depth, data will not emerge immediately.

1. The downstream L2 DMA Controller must monitor the **`final_valid_o`** signal.
2. Whenever `final_valid_o == 1`, capture `final_data_o`.
3. **Data Counts to Expect:**
   * If `pool_en_i = 0`: The hardware will output **16** valid vectors (each vector is 16 bytes wide).
   * If `pool_en_i = 1`: The pooling engine compresses 2 rows into 1. The hardware will output only **8** valid vectors. Furthermore, only the **lower 8 bytes** (`final_data_o[0:7]`) contain valid pooled data. The DMA must adjust its write-burst size to avoid writing the zero-padded upper bytes to L2 memory.

---

## 🚨 Critical Traps summary
* **Trap 1:** Do not assert `preload_i` while `drain_en_i` is active. They share the same vertical 32-bit bus.
* **Trap 2:** Do not assert `drain_en_i` for only 1 cycle. It must be held high for 16 cycles to flush all 16 rows out of the accumulators.
* **Trap 3:** Do not read `final_data_o` using a fixed cycle counter! The pipeline latency changes dynamically based on mode (FC vs CONV) and Pooling state. Always use `final_valid_o` to capture data.
