# Hardware/Memory/Development

---
# Table of Contents
- [Hardware/Memory/Development](#hardwarememorydevelopment)
- [Table of Contents](#table-of-contents)
- [L1 IFMap Buffer Developer \& Integrator Guide](#l1-ifmap-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls)
    - [1. The Reload/Push Concurrency](#1-the-reloadpush-concurrency)
    - [2. Kernel Width (K\_w) Sensitivity](#2-kernel-width-k_w-sensitivity)
    - [3. Skew Latency](#3-skew-latency)
    - [4. Memory Depth Constraints](#4-memory-depth-constraints)
- [L1 Memory Bias Buffer Developer \& Integrator Guide](#l1-memory-bias-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-1)
    - [1. The Power-of-2 FIFO Depth Rule](#1-the-power-of-2-fifo-depth-rule)
    - [2. FWFT Timing (0-Cycle Pop)](#2-fwft-timing-0-cycle-pop)
    - [3. Write Mask vs Read Mask Interactions](#3-write-mask-vs-read-mask-interactions)
- [L1 Weight Buffer Developer \& Integrator Guide](#l1-weight-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-2)
    - [1. The Reload-Push Conflict](#1-the-reload-push-conflict)
    - [2. FC Mode Latency Shift](#2-fc-mode-latency-shift)
    - [3. Operand Isolation (Power Gating)](#3-operand-isolation-power-gating)
    - [4. Skew Engine Flushing](#4-skew-engine-flushing)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap)
- [L2 Bias Buffer Developer \& Integrator Guide](#l2-bias-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-3)
    - [1. The Ping-Pong Selection "Dead Zone"](#1-the-ping-pong-selection-dead-zone)
    - [2. DMA vs. AGU Access Asymmetry](#2-dma-vs-agu-access-asymmetry)
    - [3. Parallel Read Power Surge](#3-parallel-read-power-surge)
    - [4. Reset Behavior (Non-Volatile SRAM)](#4-reset-behavior-non-volatile-sram)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap-1)
- [L2 IFMap Buffer Developer \& Integrator Guide](#l2-ifmap-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-4)
    - [1. The "Off-by-One" Latency Trap](#1-the-off-by-one-latency-trap)
    - [2. DMA Ignores the Mask](#2-dma-ignores-the-mask)
    - [3. Mask Propagation to L1](#3-mask-propagation-to-l1)
    - [4. Selector Hazards](#4-selector-hazards)
  - [🚨 Integration Note: Power Management](#-integration-note-power-management)
- [L2 OFMap Buffer Developer \& Integrator Guide](#l2-ofmap-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-5)
    - [1. The Systolic Normalization Requirement](#1-the-systolic-normalization-requirement)
    - [2. Ping-Pong "Swap" Hazards](#2-ping-pong-swap-hazards)
    - [3. Read Latency Synchronization](#3-read-latency-synchronization)
    - [4. Mask-Driven Power Savings](#4-mask-driven-power-savings)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap-2)
- [L2 Weight Buffer Developer \& Integrator Guide](#l2-weight-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-6)
    - [1. The Ping-Pong Logic Inversion](#1-the-ping-pong-logic-inversion)
    - [2. X-State Simulation Handling](#2-x-state-simulation-handling)
    - [3. Read Latency (1-Cycle)](#3-read-latency-1-cycle)
    - [4. Row Masking and Zeroing](#4-row-masking-and-zeroing)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap-3)
- [Memory Subsystem Developer \& Integrator Guide](#memory-subsystem-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-7)
    - [1. Cumulative Read Latency](#1-cumulative-read-latency)
    - [2. Ping-Pong Synchronization](#2-ping-pong-synchronization)
    - [3. Backpressure Monitoring](#3-backpressure-monitoring)
    - [4. Mask Propagation Pipeline](#4-mask-propagation-pipeline)
  - [🛠 Integration Check: The "Wavefront meeting point"](#-integration-check-the-wavefront-meeting-point)

---
# L1 IFMap Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Reload/Push Concurrency
**Rule:** `reload_i` does not block `push`.
**Why:** In high-performance scenarios, the controller may attempt to load the first row of a new tile on the exact same cycle the FIFO is being cleared. The logic specifically allows `wr_ptr` to reset and then immediately increment to `1` if a valid L2 write is detected during reload.

### 2. Kernel Width (K_w) Sensitivity
**Rule:** If `kernel_w_i` is set to 1, the FSM skips the `SHIFT` state.
**Why:** For $1 \times 1$ convolutions or FC layers, shifting is unnecessary. The FSM transitions immediately to `conv_row_has_fed_o` to maintain maximum throughput. Ensure your controller handles this 1-cycle latency difference.

### 3. Skew Latency
**Rule:** Data at `ifmap_data_o[15]` is delayed by 15 cycles relative to `ifmap_data_o[0]`.
**Why:** This is the intended systolic wavefront. Upstream logic (like weight loading) must be synchronized to this 15-cycle ramp-up period to ensure weights and IFMaps meet at the correct PE at the correct time.

### 4. Memory Depth Constraints
**Rule:** `L1_IFMAP_DEPTH` must be at least as large as the maximum supported `kernel_h_i`.
**Why:** If the depth is smaller than the kernel height, the window backtracking logic will overwrite data that is still needed for the current convolution window, leading to functional failure.

---
# L1 Memory Bias Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Power-of-2 FIFO Depth Rule
**Rule:** `L1_BIAS_DEPTH` **must** be a power of 2 (e.g., 16, 32).
**Why:** The `l1_bias_full_o` status logic relies on evaluating the highest bit (Wrap-around bit) of the pointers:
`assign full = (wr_ptr[AW] != rd_ptr[AW]) && (wr_ptr[AW-1:0] == rd_ptr[AW-1:0]);`
This standard FIFO logic completely breaks if the depth is not a power of 2, leading to false full/empty readings.

### 2. FWFT Timing (0-Cycle Pop)
**Rule:** Data on `l1_bias_data_o` is valid *before* you assert `preload_pulse_i`.
**Why:** Because of the First-Word Fall-Through design, the downstream compute array should sample `l1_bias_data_o` on the exact same clock edge that it asserts `preload_pulse_i`. If you wait for the next clock cycle, the `rd_ptr` will have already moved, and you will accidentally sample the *next* bias vector.

### 3. Write Mask vs Read Mask Interactions
* `l2_bias_we_i` (Write Mask) permanently destroys incoming data, replacing it with `0` inside the SRAM.
* `preload_mask_i` (Read Mask) temporarily hides data. If you write valid data but apply a `0` read mask, the output is `0`. If you later change the read mask to `1` (without popping), the valid data reappears.
**Best Practice:** Always use both correctly. Use the Write mask to clean up L2 padding, and use the Read mask to dynamically power-gate inactive rows during computation.

---
# L1 Weight Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Reload-Push Conflict
**Rule:** If `reload_i` and `l2_weight_valid_i` are both HIGH, data is successfully written to Index 0.
**Why:** To maximize throughput, the hardware allows the first row of a new weight tile to be loaded on the same cycle the read pointer is reset. The logic overrides the standard wrap-around pointers to force `wr_ptr` to `1` and `fifo_cnt` to `1` during this specific conflict.

### 2. FC Mode Latency Shift
**Rule:** Latency drops to **0 cycles** when `fc_mode_i` is enabled.
**Why:** In Convolution mode, weights for Row 15 are delayed by 15 cycles relative to Row 0. In Fully-Connected (FC) mode, the skew engine is entirely bypassed.
*Impact:* If your software driver expects a 15-cycle ramp-up during FC mode, the hardware will have already consumed the data. Ensure the compute controller adjusts the `pop_i` timing based on the `fc_mode_i` flag.

### 3. Operand Isolation (Power Gating)
**Rule:** If `l1_weight_mask_i[n]` is `0`, Row `n` will never see a valid signal or data toggling.
**Why:** To save dynamic power in the Systolic Array, weights are strictly zeroed at the L1 boundary if the specific row is not needed for the current computation.
*Best Practice:* Always drive the mask according to the actual matrix size being processed to prevent the multiplier trees in the PEs from switching unnecessarily.

### 4. Skew Engine Flushing
**Rule:** The skew registers are synchronously cleared when `fc_mode_i` OR `reload_i` is high.
**Why:** This prevents stale data from a previous Convolution tile from "leaking" into a new operation. When switching from CONV to FC mode, the shift registers are emptied immediately to ensure a clean bypass path.

## 🚨 Testbench Indexing Trap

When verifying the weight delivery, remember that this module feeds the **North Boundary** (Vertical inputs):

```systemverilog
// Row 0 Weight: Cycle T
// Row 1 Weight: Cycle T+1
// ...
// Row 15 Weight: Cycle T+15
```
Because weights move vertically down through the array, the skew ensures that the weights arrive at the internal PEs exactly when the corresponding IFMaps arrive from the West. If you see weights "drifting" in simulation, check if skew_en_i is being gated by a stall signal accidentally.

- - -
# L2 Bias Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Ping-Pong Selection "Dead Zone"
**Rule:** Never toggle `bias_bank_sel_i` while a DMA write burst or an AGU compute tile is in progress.
**Why:** This control signal acts as a hard-switch for the memory chip-select logic. If flipped mid-burst, the remaining data in the DMA stream will be written to the "Active" bank being used for computation, leading to catastrophic data corruption and silent arithmetic errors.
*Best Practice:* The CSU should only toggle this bit during the "Inter-Tile" idle state.

### 2. DMA vs. AGU Access Asymmetry
**Rule:** DMA writes are **Scalar** (1 bank at a time); AGU reads are **Vector** (All banks at once).
**Why:** The L2 Bias Buffer is optimized for systolic draining. While the DMA engine loads biases one-by-one to save interconnect bandwidth, the AGU must provide a full row of 16 biases to the compute engine in a single cycle to keep the pipeline fed.
*Requirement:* Ensure the DMA controller iterates through `l2_bias_wr_bank_i` correctly to fill the entire vector before the AGU starts the next tile.

### 3. Parallel Read Power Surge
**Rule:** Be mindful of the simultaneous read-out of 16 SRAM banks.
**Why:** The `agu_vector_read` block is purely combinational (asynchronous read). When `agu_bias_rd_addr_i` toggles, 16 separate 32-bit RAM arrays switch their output drivers simultaneously.
*Impact:* This creates a significant localized power spike. In ASIC implementations, ensure sufficient decoupling capacitors (Decaps) are placed near the Bias Buffer cluster.

### 4. Reset Behavior (Non-Volatile SRAM)
**Rule:** `rst_async_n_i` does NOT clear the SRAM contents.
**Why:** To save area, the `ping_ram` and `pong_ram` are implemented as memory arrays, not flip-flops. Only the control pointers in the external CSU are reset.
*Requirement:* The system software must explicitly zero-out the bias buffers via DMA if a "clean slate" is required for a new model execution.

## 🚨 Testbench Indexing Trap

When verifying the Ping-Pong logic, ensure your testbench monitors the **Hidden Bank**:

```systemverilog
// If bias_bank_sel_i == 0
assert(top.u_l2_bias.pong_ram[bank][addr] == dma_expected_data);
assert(top.l2_bias_data_vec_o[bank]       == ping_ram_preloaded_data);
```
Errors often occur where the DMA and AGU are accidentally routed to the same cluster. Always check that the bank not being read by the compute engine is the one receiving DMA data.

- - -
# L2 IFMap Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Off-by-One" Latency Trap
**Rule:** The AGU must expect data exactly **one clock cycle after** asserting `agu_ifmap_rd_en_i`.
**Why:** To ensure timing closure at high frequencies, this module uses a registered output stage. If your compute controller assumes asynchronous/combinational data (like the Bias Buffer), the IFMap inputs to the Systolic Array will be misaligned with the weights by one cycle.

### 2. DMA Ignores the Mask
**Rule:** The `ifmap_col_mask_i` only applies to **Reads**, not **Writes**.
**Why:** The DMA engine is designed for full-bandwidth background loading. It always updates the entire bank width to maximize DRAM efficiency. The mask is strictly a power-saving and operand-isolation feature for the compute-facing read side.

### 3. Mask Propagation to L1
**Rule:** Always use the output `l2_ifmap_we_o` to drive the L1 buffer's write-enable.
**Why:** Because the L2 data is registered, the mask must also be latched internally to remain synchronized with the data it describes. Using the raw `ifmap_col_mask_i` at the L1 boundary would result in the mask arriving one cycle early relative to the data.

### 4. Selector Hazards
**Rule:** Toggling `ifmap_sel_i` mid-computation will result in non-deterministic data.
**Why:** There is no internal protection logic for mid-cycle switching. The selector changes the routing for both the read address and the data muxes.
*Requirement:* The Control and Status Unit (CSU) must ensure that the Systolic Array is idle and the DMA burst is complete before flipping the Ping-Pong clusters.

## 🚨 Integration Note: Power Management
The `ifmap_col_mask_i` is the primary mechanism for reducing the accelerator's power profile during small-kernel convolutions (e.g., $1 \times 1$). By zeroing bits in the mask, the internal SRAM read-enables are de-asserted, preventing the bit-lines of unused banks from discharging.

- - -
# L2 OFMap Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Systolic Normalization Requirement
**Rule:** The Write-Back AGU must map systolic drain cycles to specific L2 addresses to "normalize" the data.
**Why:** The systolic array drains data in a time-multiplexed fashion (Row 15 exits at Cycle 0, Row 0 exits at Cycle 15).
*Requirement:* To store the feature map in standard spatial order, the `agu_wb_addr_i` should typically decrement or follow a mapping function so that the last row drained from the array (Row 0) ends up at the first address of the buffer.

### 2. Ping-Pong "Swap" Hazards
**Rule:** Only toggle `ofmap_pp_sel_i` when the compute task is finished AND the DMA drain is complete.
**Why:** Toggling the selector mid-transaction will swap the read/write targets. This causes the compute engine to overwrite valid data currently being read by the DMA, or forces the DMA to read garbage data from the bank currently being written to.

### 3. Read Latency Synchronization
**Rule:** The Consumer (Pooling/DMA) must wait exactly **1 clock cycle** for data to appear on `pool_dma_rd_data_o`.
**Why:** Unlike the Bias Buffer (combinational), the OFMap buffer uses a registered output stage to maintain timing closure at 1GHz+. Ensure your DMA control logic accounts for this 1-cycle pipeline delay.

### 4. Mask-Driven Power Savings
**Rule:** Always drive `wb_col_mask_i` according to the actual output width of the CNN layer.
**Why:** If the layer width is only 8 pixels, but the mask is `16'hFFFF`, the remaining 8 banks will still perform write cycles, wasting dynamic power in the sense amplifiers and bit-lines.

## 🚨 Testbench Indexing Trap

When verifying the output, remember the **Double-Buffer Flip**:
```systemverilog
// If sel = 0, we verify compute data landing in Tile A
assert(top.u_l2_ofmap.tile_a[col][row] == compute_result);
// And verify DMA is reading previous data from Tile B
assert(top.pool_dma_rd_data_o == tile_b_preloaded_data);
```
Ensure your simulation monitors both tiles to confirm that the "Consumer" never sees a partial/incomplete write from the current "Producer" task.

- - -
# L2 Weight Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Ping-Pong Logic Inversion
**Rule:** Ensure the compute controller and DMA controller agree on the `pingpong_sel_i` mapping.
**Why:** In this module, `1` means DMA is loading Ping while AGU is reading Pong.
*Common Error:* If the software driver flips this bit prematurely, the Systolic Array will start reading half-written data from the DMA port, leading to non-deterministic results.

### 2. X-State Simulation Handling
**Rule:** The write logic defaults to **Pong** if `pingpong_sel_i` is in an unknown state (`X`).
**Why:** To prevent simulation "poisoning" where data is written to both or neither clusters due to an uninitialized control register. Always ensure `pingpong_sel_i` is driven to a valid `0` or `1` before `dma_wgt_valid_i` is asserted.

### 3. Read Latency (1-Cycle)
**Rule:** The Weight L1 buffer must be prepared to capture data exactly **one cycle after** the L2 AGU request.
**Why:** To maintain 1GHz+ timing closure, weights are read into a register before exiting the L2. This pipeline stage must be accounted for in the global compute FSM to ensure Weights and IFMaps arrive at the PE array synchronously.

### 4. Row Masking and Zeroing
**Rule:** Rows disabled by `row_mask_i` are strictly forced to `8'h00`.
**Why:** This is a hardware-level **Operand Isolation** feature. By Clamping unused rows to zero at the L2 output, we prevent toggle propagation through the high-fanout distribution buses and the PE multiplier trees, saving significant dynamic power.

## 🚨 Testbench Indexing Trap

When verifying weight tiles, remember that weights are usually stored in a **Bank-Major** format to support vertical injection:
```systemverilog
// Bank 0  -> Row 0 of Systolic Array
// Bank 15 -> Row 15 of Systolic Array
```
If your weights appear "transposed" in simulation results, check the DMA mapping in the testbench to ensure `dma_wgt_data_i[b]` is mapping to the correct physical bank `b`.

- - -
# Memory Subsystem Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Cumulative Read Latency
**Rule:** Account for the **2-cycle base latency** before the systolic wavefront begins.
**Why:** Data passes through a registered L2 output (Cycle 1) and then through the L1 FWFT/Shift-Register stage (Cycle 2).
*Integration:* The CSU FSM must pulse the L2 `rd_en` two cycles before it expects the first `ifmap_valid_o` to reach the PE array.

### 2. Ping-Pong Synchronization
**Rule:** The `sel` signals for IFMap, Weight, and Bias are independent but must be switched atomically between tiles.
**Why:** While the architecture supports running different Ping-Pong phases for weights and features (e.g., for Weight Stationary vs Output Stationary), the top-level FSM must ensure no L2 cluster is swapped while a `pop` sequence is active in the corresponding L1.

### 3. Backpressure Monitoring
**Rule:** Always monitor `l1_ifmap_empty_o` and `l1_weight_empty_o` to gate the compute clock.
**Why:** If the DMA fails to fill the L2 buffer in time, the L1 buffers will run dry. The `memory_top` status flags must be used to stall the systolic array's execution to prevent functional failure.

### 4. Mask Propagation Pipeline
**Rule:** Masks follow the data path.
**Why:** `csu_ifmap_col_mask_i` is latched in L2, then passed to L1, then applied to the output. This ensures that even if the CSU changes the mask for the *next* operation, the *current* data in flight still carries its original isolation properties.

## 🛠 Integration Check: The "Wavefront meeting point"
The primary goal of this subsystem is to ensure that `ifmap_data_o[0]` and `weight_data_o[0]` arrive at PE(0,0) on the same cycle. Since both the IFMap and Weight L1 buffers use identical diagonal skew engines, they are inherently synchronized, provided the CSU pulses their `pop` signals simultaneously.
