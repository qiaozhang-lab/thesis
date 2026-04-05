# Hardware/CSU/Development

- - -
# Table of Contents
- [Hardware/CSU/Development](#hardwarecsudevelopment)
- [Table of Contents](#table-of-contents)
- [Bias AGU Developer \& Integrator Guide](#bias-agu-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls)
    - [1. The "Burst-of-One" Architectural Assumption](#1-the-burst-of-one-architectural-assumption)
    - [2. Base Address Stability](#2-base-address-stability)
    - [3. L1 Backpressure Handling](#3-l1-backpressure-handling)
    - [4. Zero-Latency Pipeline Handshake](#4-zero-latency-pipeline-handshake)
  - [🚨 Integration Note: Task Scheduling](#-integration-note-task-scheduling)
- [IFMap AGU Developer \& Integrator Guide](#ifmap-agu-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-1)
    - [1. The IC Barrier Handshake](#1-the-ic-barrier-handshake)
    - [2. Almost Full vs. Full](#2-almost-full-vs-full)
    - [3. FC Length precision](#3-fc-length-precision)
    - [4. Sliding Window Reset](#4-sliding-window-reset)
- [Weight AGU Developer \& Integrator Guide](#weight-agu-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-2)
    - [1. The Zero-Length Trap](#1-the-zero-length-trap)
    - [2. Barrier Deadlock](#2-barrier-deadlock)
    - [3. Backpressure Timing](#3-backpressure-timing)
    - [4. Base Address Stability](#4-base-address-stability)
- [Write-Back AGU Developer \& Integrator Guide](#write-back-agu-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-3)
    - [1. The "Temporal-to-Spatial" Reverse Addressing](#1-the-temporal-to-spatial-reverse-addressing)
    - [2. The Fixed 16-Row Barrier](#2-the-fixed-16-row-barrier)
    - [3. Deskew FIFO Dependency](#3-deskew-fifo-dependency)
    - [4. Zero-Overhead Timing](#4-zero-overhead-timing)
  - [🚨 Testbench Indexing Trap](#-testbench-indexing-trap)
- [Pooling Unit Developer \& Integrator Guide](#pooling-unit-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-4)
    - [1. The "Even-then-Odd" Row Dependency](#1-the-even-then-odd-row-dependency)
    - [2. Boundary Masking (`activate_col_i`)](#2-boundary-masking-activate_col_i)
    - [3. Pipeline Alignment (OFMap Latency)](#3-pipeline-alignment-ofmap-latency)
    - [4. Average Pooling Precision](#4-average-pooling-precision)
  - [🚨 Integration Note: DMA Triggering](#-integration-note-dma-triggering)
- [External Write-Back AGU Developer \& Integrator Guide](#external-write-back-agu-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-5)
    - [1. The 1-Cycle SRAM Read Latency](#1-the-1-cycle-sram-read-latency)
    - [2. Global vs. Local Counters](#2-global-vs-local-counters)
    - [3. Stride Arithmetic Overflow](#3-stride-arithmetic-overflow)
    - [4. Burst Length Limits](#4-burst-length-limits)
  - [🛠 Integration Note: DMA Handshaking](#-integration-note-dma-handshaking)
- [CSU Register File Developer \& Integrator Guide](#csu-register-file-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-6)
    - [1. The Shadow Bank "Commit" Requirement](#1-the-shadow-bank-commit-requirement)
    - [2. Counter Aliasing (Read-Only Telemetry)](#2-counter-aliasing-read-only-telemetry)
    - [3. Interrupt W1C (Write-1-to-Clear)](#3-interrupt-w1c-write-1-to-clear)
    - [4. Illegal Address Signature](#4-illegal-address-signature)
  - [🛠 Integration Note: Atomic Swapping](#-integration-note-atomic-swapping)
- [CSU Main FSM Developer \& Integrator Guide](#csu-main-fsm-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-7)
    - [1. The "Wait Data" Deadlock](#1-the-wait-data-deadlock)
    - [2. Conv Win Fed Latch Logic](#2-conv-win-fed-latch-logic)
    - [3. Multi-IC Switch Barrier](#3-multi-ic-switch-barrier)
    - [4. FC Mode Pop Logic](#4-fc-mode-pop-logic)
  - [🛠 Scaling Guidelines](#-scaling-guidelines)
- [CSU Top-Level Developer \& Integrator Guide](#csu-top-level-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-8)
    - [1. The Hardware "Busy" Lock](#1-the-hardware-busy-lock)
    - [2. Thermometer Code Masking (`csu_l1_ifmap_mask_o`)](#2-thermometer-code-masking-csu_l1_ifmap_mask_o)
    - [3. Pooling Write-Back Logic](#3-pooling-write-back-logic)
    - [4. OFMap Ping-Pong Toggling](#4-ofmap-ping-pong-toggling)
  - [🛠 Integration Note: Interrupt Management](#-integration-note-interrupt-management)

- - -
# Bias AGU Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Burst-of-One" Architectural Assumption
**Rule:** This AGU only performs a single-vector fetch per trigger.
**Why:** The Bias L2 provides the entire bank-width (16 banks) in one parallel read. Since the L1 is designed to accept this parallel vector and then serialize it internally, the AGU does not need a counter-based burst logic.
*Note:* If you need to load multiple bias rows, the CSU Master FSM must pulse `bias_fetch_start_i` multiple times.

### 2. Base Address Stability
**Rule:** `reg_bias_base_addr_i` must remain stable from the assertion of `bias_fetch_start_i` until `bias_fetch_done_o` is received.
**Why:** The AGU does not feature an internal address latch to save area. It combinationally assigns the register input to the L2 address bus during the `ST_FETCH` state.

### 3. L1 Backpressure Handling
**Rule:** If `l1_bias_full_i` is HIGH, the AGU will remain in the `ST_FETCH` state indefinitely.
**Why:** To ensure no bias data is lost, the FSM waits for the L1 buffer to clear before asserting the L2 read enable.
*Best Practice:* Monitor the `bias_fetch_done_o` in the CSU to implement a watchdog timer if the system is prone to deadlocks.

### 4. Zero-Latency Pipeline Handshake
**Rule:** The `agu_l1_bias_push_o` is logically tied to the L2 read enable.
**Why:** This assumes a zero-latency or combinational read-out from the L2 Bias SRAM. If the L2 Bias Buffer is upgraded to a registered output (1-cycle latency), this AGU must be updated to include a matching 1-cycle delay for the `push` signal to maintain data-control alignment.

## 🚨 Integration Note: Task Scheduling
When the CSU initiates a new Tile, the Bias AGU should be triggered **first**. This ensures the biases are resident in L1 before the systolic array begins its compute-and-drain phase, as the biases are the first operands required by the vertical draining daisy-chain.

- - -
# IFMap AGU Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The IC Barrier Handshake
**Rule:** When `is_multi_ic_i` is HIGH, the AGU **will stall** after every $K_H$ rows.
**Why:** This prevents the AGU from over-running the Compute Engine. The AGU waits in `ST_WAIT_SWITCH`. If the Top FSM fails to send `ctrl_switch_pulse_i`, the system will deadlock. Ensure the Compute Controller is configured to signal when it is ready for the next channel.

### 2. Almost Full vs. Full
**Rule:** Use `almost_full` (with a margin of at least 2) for the `l1_ifmap_almost_full_i` input.
**Why:** Due to the 1-cycle registered read latency of the L2 SRAM, there is data "in-flight" after the AGU de-asserts `rd_en`. Using a standard `full` signal would lead to data loss.

### 3. FC Length precision
**Rule:** `fc_len_i` is a 32-bit `WORD_W`.
**Why:** Fully connected layers can span the entire depth of the global buffer. Ensure the CSU software driver does not truncate this value when writing to the shadow registers.

### 4. Sliding Window Reset
**Rule:** The backtracking logic resets every time `start_pulse_i` is received.
**Why:** `start_pulse_i` indicates a new tile. If the AGU is mid-convolution, receiving this pulse will force it back to the base address and the $K_H$ fetch sequence.

- - -
# Weight AGU Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Zero-Length Trap
**Rule:** `win_fetch_len_i` must never be `0`.
**Why:** The FSM includes a safety check in the `IDLE` state. If `win_fetch_len_i` is `0`, the AGU will ignore the `start_pulse_i` and remain in `IDLE` forever, potentially deadlocking the CSU.

### 2. Barrier Deadlock
**Rule:** In `is_multi_ic_i` mode, the Top FSM **must** provide a `ctrl_switch_pulse_i` to proceed to the next channel.
**Why:** The AGU has no timeout mechanism. If it reaches the end of a channel fetch and the Top FSM is stalled or fails to pulse the switch signal, the AGU will stay in `WAIT_SWITCH` indefinitely.

### 3. Backpressure Timing
**Rule:** The L1 buffer should drive `almost_full` with a margin of at least 2 entries.
**Why:** Due to the 1-cycle registered read latency of the L2 SRAM, up to 2 weight vectors might be "in flight" after the AGU de-asserts `l2_wgt_rd_en_o`.

### 4. Base Address Stability
**Rule:** The CSU should not modify `wgt_base_addr_i` while the AGU is not in `IDLE`.
**Why:** The AGU latches/uses the base address only at the moment of `start_pulse_i`. Changing registers during an active fetch will result in inconsistent tile addressing.

- - -
# Write-Back AGU Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Temporal-to-Spatial" Reverse Addressing
**Rule:** Addressing must start at **15** and decrement to **0**.
**Why:** Due to the vertical daisy-chain draining mechanism of the systolic array, the first row to exit the hardware (at Cycle 0) is physically the bottom-most row (**Row 15**). To restore a standard image format in memory, we must store this first-out row at the highest address.
*Failure Impact:* Using an incremental counter (`0 -> 15`) will result in a vertically mirrored feature map in the L2 buffer.

### 2. The Fixed 16-Row Barrier
**Rule:** Even if the actual tile height (`tile_h_i`) is less than 16, the AGU **must** wait for 16 valid pulses before asserting `done`.
**Why:** The physical systolic array always drains 16 rows to clear the internal pipelines. Terminating the write-back early (e.g., at row 8) would leave stale data in the systolic array and potentially cause a Ping-Pong buffer swap while the hardware is still "leaking" data from the previous task.

### 3. Deskew FIFO Dependency
**Rule:** This module must only be connected to the output of the **Deskew FIFO**.
**Why:** The systolic array produces a staggered (diagonal) wavefront. If this AGU is connected directly to the array output without deskewing, the vertical normalization will be correct, but the horizontal pixels will be shifted in time, causing a diagonal shear in the data.

### 4. Zero-Overhead Timing
**Rule:** `buf_wr_en_o` is a direct wire-through of `final_valid_i`.
**Why:** This ensures zero-latency write-back. As soon as the Compute Subsystem presents a deskewed row, it is immediately committed to the L2 SRAM cluster. Ensure the L2 OFMap Buffer can handle same-cycle address/enable assertion.

## 🚨 Testbench Indexing Trap
In your verification environment, ensure your reference model accounts for the decremental storage:
```systemverilog
// Reference Model Check
for (int i = 0; i < 16; i++) begin
    // Hardware Row 'i' arrives at Time 'i'
    // Stored at Address (15 - i)
    check(l2_buffer[15 - i], golden_row[15 - i]);
end
```

- - -
# Pooling Unit Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Even-then-Odd" Row Dependency
**Rule:** An "Even" row (`is_odd_row_i = 0`) must always be processed before its corresponding "Odd" row (`is_odd_row_i = 1`).
**Why:** The 2x2 reduction is split into two phases. The even row results are cached in the internal `line_buf`. The odd row logic performs the vertical reduction against this cache. If rows are processed out of order, the pooling results will be mathematically incorrect.

### 2. Boundary Masking (`activate_col_i`)
**Rule:** Always configure `activate_col_i` to match the actual valid pixel count after pooling.
**Why:** The `horizontal_reduction` block zeros out any pixels beyond the `activate_col_i` limit. This prevents stale data from the OFMap scratchpad (from previous smaller tiles) from "leaking" into the pooled results.

### 3. Pipeline Alignment (OFMap Latency)
**Rule:** The logic assumes a **1-cycle read latency** from the OFMap buffer.
**Why:** `buf_rd_en_o` is asserted at `oc_cnt`, but data arrives at `oc_cnt_q`. The `vertical_reduction` block is triggered by `process_q` (delayed version of state) to ensure the reduction happens exactly when the SRAM read data is stable.

### 4. Average Pooling Precision
**Rule:** Average pooling uses an arithmetic right shift (`>>> 1`).
**Why:** This implements a floor-average. For signed 8-bit data, ensure the upstream data is properly sign-extended if the internal accumulator width is ever expanded beyond `BYTE_W`.

## 🚨 Integration Note: DMA Triggering
The `pool_to_ext_req_o` signal is generated at the end of every **Odd** row. The system DMA should be programmed to interpret this as a request to move the `8-pixel x activate_row` block from the pooling unit's output stream to external memory.


- - -
# External Write-Back AGU Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The 1-Cycle SRAM Read Latency
**Rule:** The AGU must wait for one cycle after `buf_rd_en_o` before asserting `dma_valid_o`.
**Why:** The L2 OFMap Buffer is an SRAM-based scratchpad with registered outputs. Data requested at Cycle $T$ is only available at Cycle $T+1$.
*Implementation:* The logic uses `valid_q` to track in-flight data. If the DMA stalls (`dma_ready_i` = 0), the AGU must stop requesting new data from SRAM to avoid overwriting the output register.

### 2. Global vs. Local Counters
**Rule:** `global_row_cnt` must ONLY be reset by `task_start_i`.
**Why:** In pooling scenarios, the Pooling Unit may trigger 16 individual single-row bursts. To ensure each row is stored at the correct DRAM offset ($SADDR + n \times LSTRIDE$), the AGU maintains a persistent global counter. Resetting this between bursts will cause all pooled rows to overwrite each other at the base address.

### 3. Stride Arithmetic Overflow
**Rule:** Ensure `wb_ext_lstride_i` is large enough to prevent row overlapping in DRAM.
**Why:** The address calculation `(global_row_cnt * lstride)` is performed in 32-bit space. If the stride is incorrect or the feature map is exceptionally large, the address may wrap around, corrupting other system memory regions.

### 4. Burst Length Limits
**Rule:** `burst_len_i` should not exceed 16 for a single L2 buffer tile.
**Why:** The local `buf_rd_addr_o` is truncated to 4 bits (`3:0`). Attempting a burst longer than 16 will cause the local buffer address to wrap around, resulting in the same local data being sent multiple times to different DRAM locations.

## 🛠 Integration Note: DMA Handshaking
This AGU acts as the **Master** of the DMA request. It will hold `dma_valid_o` and the current `dma_addr_o` stable until the DMA controller provides a `dma_ready_i` pulse, adhering to standard AXI-Stream-like handshaking.

- - -
# CSU Register File Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Shadow Bank "Commit" Requirement
**Rule:** After writing all parameters to the Pending Bank, the software **must** write `1` to bit `[8]` of register `0x00`.
**Why:** The Register File uses a Shadow-Bank architecture. Writing to registers only updates the "Pending" set. The hardware ("Active" bank) will not see any changes until bit `[8]` (Update Request) is set AND the hardware is `IDLE`.
*Best Practice:* Treat `0x00` with bit `8` as the "Execute" command.

### 2. Counter Aliasing (Read-Only Telemetry)
**Rule:** Reading registers `0x08` and `0x0C` returns different values than what was written.
**Why:** To allow high-speed polling, the hardware aliases the **Active Counters** into the upper 16 bits of these registers during a READ operation.
- **Write 0x08:** `[31:16]=compute_num, [15:0]=tile_num`
- **Read 0x08:** `[31:16]=CURRENT_compute_cnt, [15:0]=tile_num`
*Software Tip:* Use these registers to draw progress bars or calculate remaining estimated time.

### 3. Interrupt W1C (Write-1-to-Clear)
**Rule:** Bits `[2:1]` of register `0x04` are Write-1-to-Clear.
**Why:** When the hardware completes a tile or layer, it latches an internal interrupt flag. To acknowledge and clear these flags, the CPU must write a `1` to the respective bit. Writing a `0` has no effect.

### 4. Illegal Address Signature
**Rule:** Accessing any address outside the range `0x00 - 0x54` returns `32'hDEADBEEF`.
**Why:** This provides a "Hardware Canary" for software debugging. If the driver receives `0xDEADBEEF`, it indicates an out-of-bounds pointer or an unmapped CSR access in the driver code.

## 🛠 Integration Note: Atomic Swapping
The `update_active_o` signal is perfectly synchronized. It ensures that all parameters for the next task (weights, base addresses, kernel sizes) are latched into the hardware execution plane on the exact same clock edge, preventing "partial configuration" bugs.

- - -
# CSU Main FSM Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The "Wait Data" Deadlock
**Rule:** Ensure all three L2 AGUs (IFMap, Weight, Bias) are triggered before the Main FSM reaches `ST_WAIT_DATA`.
**Why:** The FSM will stall in `ST_WAIT_DATA` until **all three** L1 buffers report "not empty". If software forgets to load biases, the FSM will wait indefinitely, appearing like a system hang.

### 2. Conv Win Fed Latch Logic
**Rule:** The FSM must continue to run for `more_cycles2win_num` cycles after the L1 buffer finishes shifting.
**Why:** Because of the systolic nature (Wavefront), the last pixel enters the array at cycle $T$, but it takes $W-1$ more cycles for that pixel to reach the last column. The `conv_win_has_fed_latch` handles this "tail latency" to ensure all computation is finished before draining begins.

### 3. Multi-IC Switch Barrier
**Rule:** `ctrl_switch_pulse_o` is a 1-cycle pulse.
**Why:** This pulse releases the AGUs from their `WAIT_SWITCH` states. If the AGU is not ready when the FSM pulses, the system may skip a channel or get out of sync. Always ensure the AGU is in the barrier state before the FSM transitions to `ST_SWITCH`.

### 4. FC Mode Pop Logic
**Rule:** In FC mode, Weight and IFMap pops are identical.
**Why:** FC mode treats weights and features as a single dot-product vector. The FSM pops both buffers at 1:1 ratio. Ensure the L2-to-L1 loading for FC mode accounts for this linear consumption.

## 🛠 Scaling Guidelines
- To support larger arrays, update `COMPUTE_DRAIN_NUM` and `PRELOAD_WAIT_NUM`.
- For deep kernel support, ensure `conv_multi_win_num_i` remains synchronized with the CSU Register File IC count.

- - -
# CSU Top-Level Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. The Hardware "Busy" Lock
**Rule:** Configuration updates to the execution plane are **ignored** while `hw_busy` is HIGH.
**Why:** The CSU uses shadow registers. Even if the CPU writes `START` to register `0x00`, the `csu_regfile` will not pulse `update_active` until the current compute task AND the current DMA egress (Write-back) task are both finished.
*Best Practice:* Software should poll register `0x04[0]` (Busy Bit) before attempting to launch a new tile.

### 2. Thermometer Code Masking (`csu_l1_ifmap_mask_o`)
**Rule:** Column masking is automatically generated based on `activate_col`.
**Why:** The CSU implements a "Thermometer Code" generator. If `activate_col` is 4, the mask becomes `16'h000F`.
*Note:* In 2D Convolution mode, the mask is automatically doubled (`activate_col << 1`) to account for the internal pixel-pairing in the sliding window logic.

### 3. Pooling Write-Back Logic
**Rule:** Enabling `POOL_EN` (`0x00[4]`) changes the DMA burst length from 16 to 1.
**Why:** Without pooling, the Write-back AGU sends a full 16-row burst to DRAM. With pooling, the `pooling_unit` generates one reduced row every two input rows. The AGU (`agu_to_ext`) is re-triggered for 1-row bursts to maintain flow control with the system DMA.

### 4. OFMap Ping-Pong Toggling
**Rule:** The OFMap scratchpad toggles cluster polarity (`pool_odd_toggle`) automatically every time a compute drain finishes.
**Why:** This allows the Compute Engine to start writing to "Tile A" immediately while the Egress Pipeline (Pooling/DMA) is still reading the finalized "Tile B".

## 🛠 Integration Note: Interrupt Management
`irq_o` is a combination of `tile_done` and `layer_done`. In high-performance drivers, use the `tile_done` interrupt to trigger the next DMA descriptor load for weights, while the `layer_done` interrupt should be used to signal the end of a complete inference pass to the OS.
