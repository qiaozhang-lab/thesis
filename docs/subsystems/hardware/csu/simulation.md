# Hardware/CSU/Simulation

- - -
# Table of Contents
- [Hardware/CSU/Simulation](#hardwarecsusimulation)
- [Table of Contents](#table-of-contents)
- [CSU Bias AGU Simulation and Verification](#csu-bias-agu-simulation-and-verification)
  - [Testbench Scenarios](#testbench-scenarios)
  - [Critical Waveform Signals](#critical-waveform-signals)
- [CSU IFMAP AGU Simulation and Verification](#csu-ifmap-agu-simulation-and-verification)
  - [Testbench Verification Items](#testbench-verification-items)
  - [Waveform Signals to Watch](#waveform-signals-to-watch)
- [CSU Weight AGU Simulation and Verification](#csu-weight-agu-simulation-and-verification)
  - [Testbench Verification Items](#testbench-verification-items-1)
  - [Critical Waveform Signals](#critical-waveform-signals-1)
- [CSU WriteBack L2 Memory OFMAP Buffer AGU Simulation and Verification](#csu-writeback-l2-memory-ofmap-buffer-agu-simulation-and-verification)
  - [Verification Checklist](#verification-checklist)
  - [Waveform Analysis](#waveform-analysis)
- [CSU Pool Unit Simulation and Verification](#csu-pool-unit-simulation-and-verification)
  - [Test Scenarios](#test-scenarios)
  - [Critical Waveform Signals](#critical-waveform-signals-2)
- [CSU WriteBack DRAM AGU Simulation and Verification](#csu-writeback-dram-agu-simulation-and-verification)
  - [Verification Checklist](#verification-checklist-1)
  - [Waveform Signals to Monitor](#waveform-signals-to-monitor)
- [CSU Register File Simulation and Verification](#csu-register-file-simulation-and-verification)
  - [Verification Checklist](#verification-checklist-2)
  - [Debugging Signals](#debugging-signals)
- [CSU Main FSM Simulation and Verification](#csu-main-fsm-simulation-and-verification)
  - [Verification Checklist](#verification-checklist-3)
  - [Key Waveform Signals](#key-waveform-signals)
- [CSU Top Simulation and Verification](#csu-top-simulation-and-verification)
  - [Verification Strategy: End-to-End Task](#verification-strategy-end-to-end-task)
  - [Critical Waveform Signals](#critical-waveform-signals-3)


- - -
# CSU Bias AGU Simulation and Verification

## Testbench Scenarios
1. **Basic Fetch:** Pulse `start` and verify `done` is received on the next cycle. Verify the address on the L2 bus matches the input base address.
2. **Backpressure Stall:** Force `l1_bias_full_i` to `1`. Pulse `start`. Verify the AGU stays in `ST_FETCH` and the L2 `rd_en` remains `0`. Release the full flag and verify the transfer completes.
3. **Sequential Tiles:** Execute 3 fetches with 3 different base addresses. Verify that each vector is pulled from the correct L2 location.

## Critical Waveform Signals
- `state_q`: Should toggle briefly between `ST_IDLE` and `ST_FETCH`.
- `agu_l1_bias_push_o`: Ensure this only pulses when `state_q == ST_FETCH`.

- - -
# CSU IFMAP AGU Simulation and Verification

## Testbench Verification Items
1. **Linear FC Test:** Verify the AGU increments addresses from `base` to `base + fc_len` without bubbles.
2. **2D Sliding Window Test:**
   - Set `compute_cnt = 0`, verify 3 rows are fetched (if $K_H=3$).
   - Set `compute_cnt = 1`, verify exactly 1 row is fetched from `base + 3`.
3. **Barrier Test:**
   - Set `is_multi_ic_i = 1`.
   - Verify `agu_switch_ready_o` goes high after $K_H$ rows.
   - Verify no more reads occur until `ctrl_switch_pulse_i` is pulsed.

## Waveform Signals to Watch
- `state_q`: Should show transitions between `FETCH` and `WAIT_SWITCH` during 3D Conv.
- `current_addr`: Ensure no address is skipped when `l1_ifmap_almost_full_i` toggles.
- `target_len`: Verify this dynamically switches between $K_H$ and $1$ in 2D Conv mode.

- - -
# CSU Weight AGU Simulation and Verification

## Testbench Verification Items
1. **Linear Burst Test:** Verify that in 2D mode, the AGU increments addresses from `base` to `base + len` without any internal bubbles.
2. **Barrier Handshake Test:**
   - Set `is_multi_ic_i = 1`.
   - Verify `agu_switch_ready_o` asserts after $K \times K$ reads.
   - Verify `l2_wgt_rd_en_o` stays LOW until `ctrl_switch_pulse_i` is toggled.
3. **Reset Resilience:** Assert `rst_async_n_i` mid-fetch and ensure the FSM returns to `IDLE` and all counters are cleared.

## Critical Waveform Signals
- `state_q`: Monitor for transitions between `FETCH_WIN` and `WAIT_SWITCH`.
- `win_cnt`: Verify it matches the expected kernel size ($K \times K$).
- `l2_wgt_addr_o`: Verify it is monotonic and strictly follows the base address offset.

- - -
# CSU WriteBack L2 Memory OFMAP Buffer AGU Simulation and Verification

## Verification Checklist
1. **Initial Address:** Ensure `buf_addr_o` jumps to `15` immediately after `start_pulse_i`.
2. **Decremental Flow:** Verify the sequence `15, 14, 13 ... 0` on the `buf_addr_o` bus across 16 `final_valid_i` pulses.
3. **Termination Accuracy:** Verify that `agu_buf_done_o` is only HIGH for one cycle and occurs precisely when the 16th row is written.
4. **Reset Integrity:** Verify that an asynchronous reset clears `row_cnt` and `current_addr` to `0`.

## Waveform Analysis
- **Focus:** The relationship between `final_valid_i` and `buf_addr_o`.
- **Check:** Ensure there is no "off-by-one" error where the address decrements *before* the write enable is sampled by the L2 SRAM.

- - -
# CSU Pool Unit Simulation and Verification

## Test Scenarios
1. **Max Pooling Boundary Test:**
   - Input a 2x2 block with a large negative value and one positive value.
   - Verify the positive value is selected.
2. **Average Pooling Test:**
   - Input `8'h04` and `8'h06`.
   - Verify the output is `8'h05` (after 2x2 reduction).
3. **Partial Tile Test:**
   - Set `activate_row_i = 8` and `activate_col_i = 4`.
   - Verify `pool_done_o` triggers after the 8th OC and that pixels 5-8 are zeroed.

## Critical Waveform Signals
- `line_buf[n]`: Monitor this during "Even" rows to ensure data is cached.
- `h_pooled`: Check the horizontal reduction logic before it hits the vertical stage.
- `pool_to_ext_req_o`: Verify it pulses ONLY after the "Odd" row processing is complete.

- - -
# CSU WriteBack DRAM AGU Simulation and Verification

## Verification Checklist
1. **Stride Logic:** Configure `lstride = 1024`. Verify that `dma_addr_o` increments by 1024 for every row valid.
2. **Backpressure Stall:** De-assert `dma_ready_i` mid-burst. Verify that `buf_rd_addr_o` stops incrementing and `dma_valid_o` stays HIGH with the correct address.
3. **Multi-Burst Continuity:**
   - Trigger a burst of 1 row.
   - Wait 10 cycles.
   - Trigger another burst of 1 row.
   - Verify that the second row's address uses `global_row_cnt = 1`.
4. **Task Reset:** Assert `task_start_i` and verify `global_row_cnt` returns to `0`.

## Waveform Signals to Monitor
- `global_row_cnt`: Ensure it persists across `agu_ext_done_o` pulses.
- `valid_q`: The pipeline status bit.
- `rd_addr_q`: Local buffer pointer; should never exceed 15.

- - -
# CSU Register File Simulation and Verification

## Verification Checklist
1. **Shadow Update Test:**
   - Write `0x1234` to `0x20`.
   - Verify `active_cfg_o.ifmap_base` remains `0`.
   - Write `1` to `0x00[8]`.
   - Verify `active_cfg_o.ifmap_base` becomes `0x1234` on the next cycle.
2. **Busy Locking Test:**
   - Set `hw_busy_i = 1`.
   - Request an update via `0x00[8]`.
   - Verify `active_cfg_o` **does not change** until `hw_busy_i` is released.
3. **Telemetry Polling:**
   - Drive `hw_compute_cnt_i = 16'hAAAA`.
   - Read `0x08`.
   - Verify the upper 16 bits of the result are `16'hAAAA`.

## Debugging Signals
- `update_pending_flag`: Monitors if software has requested a task swap.
- `pending_regs`: Inspect this in waves to see what software is staging.
- `cpu_rdata_o`: Check for `32'hDEADBEEF` to catch driver address errors.

- - -
# CSU Main FSM Simulation and Verification

## Verification Checklist
1. **Flow Transition:** Verify the FSM progresses through all 8 states during a standard 2D CONV tile.
2. **Backpressure Test:** Force `l1_weight_empty_i` to `1` during `ST_COMPUTE`. Verify that `l1_ifmap_pop_o` also stalls (Operand Synchronization).
3. **FC vs CONV:** Verify that `fc_cycles_cnt` is used in FC mode and `conv_win_has_fed_i` is used in CONV mode.
4. **Draining Timing:** Verify that `compute_drain_o` is active for exactly 16 cycles (for a 16x16 array).

## Key Waveform Signals
- `state_curr`: The primary indicator of hardware lifecycle.
- `conv_win_has_fed_latch`: Monitors the transition from "Feeding Data" to "Clearing Pipeline".
- `compute_drain_cnt`: Increments during result extraction.
- `next_ifmap_pop`: Monitors the handshake with the L1 sliding window logic.

- - -
# CSU Top Simulation and Verification

## Verification Strategy: End-to-End Task
The `tb_top.sv` should verify the following sequence:
1. **Config:** CPU writes tile parameters to CSRs.
2. **Launch:** CPU writes `0x101` to register `0x00` (Start + Update).
3. **Compute:** Monitor `hw_busy` and `compute_cnt_q`.
4. **Egress:** Verify data appearing at `dma_ext_wdata_o` matches the PPU outputs.
5. **Completion:** Wait for `irq_o` and verify `hw_busy` drops to 0.

## Critical Waveform Signals
- `cfg`: The active configuration struct; ensure it doesn't change mid-compute.
- `pool_odd_toggle`: Monitor the OFMap buffer Ping-Pong polarity.
- `all_ext_done`: Ensure the task only finishes when the last byte is committed to DRAM.
- `agu_start`: Should pulse on `start_pulse` or `internal_row_start`.
