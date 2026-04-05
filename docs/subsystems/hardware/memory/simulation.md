# Hardware/Memory/Simulation

---
# Table of Contents
- [Hardware/Memory/Simulation](#hardwarememorysimulation)
- [Table of Contents](#table-of-contents)
- [L1 Memory IFMAP Buffer Simulation \& Testing](#l1-memory-ifmap-buffer-simulation--testing)
  - [Testbench Architecture](#testbench-architecture)
    - [Key Verification Metrics](#key-verification-metrics)
  - [Test Cases Covered](#test-cases-covered)
- [L1 Memory Bias Buffer Simulation \& Testing](#l1-memory-bias-buffer-simulation--testing)
  - [Testbench Architecture](#testbench-architecture-1)
    - [Masking Verification Logic](#masking-verification-logic)
    - [Test Cases Covered](#test-cases-covered-1)
- [L1 Memory Weight Buffer Simulation \& Testing](#l1-memory-weight-buffer-simulation--testing)
  - [Testbench Architecture](#testbench-architecture-2)
    - [Visual Wavefront Verification (`run_tile_wavefront`)](#visual-wavefront-verification-run_tile_wavefront)
    - [Test Cases Covered](#test-cases-covered-2)
- [L2 Memory Bias Buffer Simulation and Verification](#l2-memory-bias-buffer-simulation-and-verification)
  - [Testbench Verification Items](#testbench-verification-items)
  - [Critical Waveform Signals](#critical-waveform-signals)
- [L2 Memory IFMAP Buffer Simulation and Verification](#l2-memory-ifmap-buffer-simulation-and-verification)
  - [Verification Scenarios](#verification-scenarios)
  - [Critical Waveform Signals](#critical-waveform-signals-1)
- [L2 Memory OFMAP Buffer Simulation and Verification](#l2-memory-ofmap-buffer-simulation-and-verification)
  - [Key Verification Items](#key-verification-items)
  - [Waveform Signals to Monitor](#waveform-signals-to-monitor)
- [L2 Memory Weight Buffer Simulation and Verification](#l2-memory-weight-buffer-simulation-and-verification)
  - [Verification Checklist](#verification-checklist)
  - [Key Waveform Signals](#key-waveform-signals)
- [Memory Top Simulation and Verification](#memory-top-simulation-and-verification)
  - [Integrated Verification Tasks](#integrated-verification-tasks)
  - [Debug Signals](#debug-signals)

---
# L1 Memory IFMAP Buffer Simulation & Testing

## Testbench Architecture
The testbench (`tb_l1memory_ifmap_buffer.sv`) is a fully self-checking, cycle-accurate verification environment.

It features a **Shadow Predictor** that mathematically calculates the expected spatial and temporal arrival of data across the 2D matrix.

### Key Verification Metrics
1. **0-Bubble Verification**: The testbench actively verifies that `pop` assertion results in immediate combinational data output (taking into account the exact `current_cycle + 2` simulator task scheduling latency).
2. **Operand Isolation Verification**: Evaluates the unused column pins during FC mode to ensure they are strictly clamped to `0`, preventing 'X' propagation and saving power.

## Test Cases Covered
* **[TEST 1]**: FIFO Capacity & Overflow Protection.
* **[TEST 2]**: FC Mode Bypass & Column Output Isolation.
* **[TEST 3]**: CONV Mode Standard 3x3 Wavefront Generation.
* **[TEST 4]**: CONV Mode Spatial Sliding & Pointer Backtracking.
* **[TEST 5]**: CONV Mode Channel Switching (No Backtracking).
* **[TEST 6]**: Operand Isolation with Bitmasks in CONV Mode.

---
# L1 Memory Bias Buffer Simulation & Testing

## Testbench Architecture
The testbench (`tb_l1memory_bias_buffer.sv`) verifies the physical memory integrity, pointer wrap-around, and the dual-masking logic.

### Masking Verification Logic
The core of the verification is checking that data only passes through if **both** the write mask and read mask allowed it:
```systemverilog
// If masked during write, SRAM has 0. If masked during read, output is forced to 0.
expected_val = (w_mask[i] & r_mask[i]) ? (expected_seed + i) : 32'd0;
```

### Test Cases Covered
* **[Test 1]**: Full Vector Push/Pop (Basic FIFO functionality).
* **[Test 2]**: Masked Channel Write. Writes partial data (16'h00FF), reads full. Verifies that hardware safely zeroes out unmasked write channels.
* **[Test 3]**: Read Operand Isolation. Writes full data, reads partial (16'hAAAA). Verifies that the combinational output clamps disabled channels to 0 instantly.
* **[Test 4]**: Back-to-Back Fill and Drain. Pushes 16 consecutive vectors to hit the full flag, then drains 16 vectors to hit the empty flag, verifying pointer wrap-around math.

---
# L1 Memory Weight Buffer Simulation & Testing

## Testbench Architecture
The testbench (`tb_l1memory_weight_buffer.sv`) focuses on verifying both the FIFO threshold logic and the highly complex Spatio-Temporal behavior of the Skew Engine.

### Visual Wavefront Verification (`run_tile_wavefront`)
Because the Skew Engine creates a physical delay staircase, verifying it programmatically can be difficult to visualize. The testbench includes a custom task that prints a cycle-by-cycle ASCII table of the data exiting the module:

```text
Visualizing Wavefront for Tile 1:
Cycle |  R0   R1   R2   R3   R4   ...
---------------------------------------
   1  |  10    -    -    -    -   ...
   2  |  20   11    -    -    -   ...
   3  |  30   21   12    -    -   ...
```
This mathematically checks that $expected_val = start_val + (expected_vec - 1)*10 + r$, ensuring that the spatial vector $[10, 11, 12...]$ perfectly unpacks into a diagonal over time.

### Test Cases Covered
* **[Test 1]**: Almost_Full Status Check. Verifies the flag triggers exactly at DEPTH - 2 (14 items) and reload_i successfully resets the counter.
* **[Test 2]**: FC Mode. Confirms flat, combinatorial wavefronts with 0 pipeline registers.
* **[Test 3]**: Realistic Tile Execution. Simulates a compute phase, a drain phase, a reload flush, and a second compute phase to ensure no data bleeds across tiles.
* **[Test 4]**: Operand Isolation. Forces an alternating mask (16'h5555) to guarantee that disabled rows actively output 0 to halt MAC toggling.

- - -
# L2 Memory Bias Buffer Simulation and Verification

## Testbench Verification Items
1. **Ping-Pong Hazard Test:** Simultaneously write to Bank 5 of Pong while reading Row 2 of Ping. Verify that data does not leak between clusters.
2. **Vector Consistency:** Write different values to all 16 banks at Address 0. Pulse `agu_bias_rd_en_i` with `addr=0` and verify the output vector matches the expected 16 unique values.
3. **Selector Toggle:** Verify that toggling `bias_bank_sel_i` immediately updates the `l2_bias_data_vec_o` with the contents of the alternate cluster.

## Critical Waveform Signals
- `ping_ram[0][0]`: Observe DMA data landing here when `sel=1`.
- `l2_bias_data_vec_o[15]`: Verify this matches `pong_ram[15][addr]` when `sel=1`.

- - -
# L2 Memory IFMAP Buffer Simulation and Verification

## Verification Scenarios
1. **Ping-Pong Isolation:**
   - Write `Pattern A` to Cluster A and `Pattern B` to Cluster B.
   - Switch `ifmap_sel_i` and verify that the compute engine only sees the expected pattern for that cluster.
2. **Masking Accuracy:**
   - Set `ifmap_col_mask_i = 23'h000001`.
   - Perform a read and verify that only `l2_ifmap_data_o[0]` contains data, while all other indices remain at their previous value or zero (depending on SRAM model).
3. **Back-to-Back Reads:**
   - Assert `agu_ifmap_rd_en_i` for multiple cycles.
   - Verify that `l2_ifmap_valid_o` stays high with a 1-cycle offset.

## Critical Waveform Signals
- `ram_a_re`: Monitor this to ensure the mask correctly gates the read enable.
- `sel_q`: Verify the 1-cycle delay in the cluster selection mux.
- `l2_ifmap_we_o`: Ensure this signal matches the input mask but is delayed by 1 cycle.

- - -
# L2 Memory OFMAP Buffer Simulation and Verification

## Key Verification Items
1. **Write Masking:** Set the mask to `16'h000F` and verify that Banks 4-15 remain unchanged even during a write strobe.
2. **Ping-Pong Hazard:** Perform a write-back and a DMA read on the same clock cycle. Verify that they are routed to different tiles and no data collision occurs.
3. **Systolic Reassembly:** Feed a sequence of data (simulating a systolic drain) and verify that the AGU addresses correctly organize the data into a sequential 16x16 image block.

## Waveform Signals to Monitor
- `tile_a[0][0]`: Verify write-back data lands here when `pp_sel=0`.
- `rd_data_q`: Observe the 1-cycle delay after `pool_dma_rd_en_i` is asserted.
- `agu_wb_wr_en_i` vs `wb_col_mask_i`: Ensure the mask is stable when the write strobe is pulsed.

- - -
# L2 Memory Weight Buffer Simulation and Verification

## Verification Checklist
1. **Cluster Isolation:** Verify that writing to Ping does not overwrite data in Pong, regardless of address overlap.
2. **Masking Verification:** Drive `row_mask_i = 16'h00FF` and verify that `l2_weight_data_o[15:8]` remain at `8'h00` during compute.
3. **Reset Integrity:** Verify that `l2_weight_valid_o` and `l2_weight_we_o` drop to 0 immediately upon `rst_async_n_i` assertion.
4. **X-State Robustness:** Test the selector with `1'bx` and ensure data is routed to the Pong branch safely.

## Key Waveform Signals
- `ping_ram[0][addr]`: Verify DMA data arrival.
- `agu_wgt_rd_en_i`: High during compute phases.
- `l2_weight_data_o`: The primary vector feeding the PE array; check for 1-cycle delay after `rd_en`.

- - -
# Memory Top Simulation and Verification

## Integrated Verification Tasks
1. **DMA-to-Compute Thread:** Verify that data written by DMA to `dma_ifmap_wdata_i` appears at `ifmap_data_o` after the Ping-Pong swap.
2. **Convolution Window Test:** Verify that `conv_win_has_fed_o` triggers exactly after $K \times K$ elements have been shifted out by the L1 IFMap buffer.
3. **FC Mode Bypass:** Verify that when `fc_mode_i` is set, all 16 `weight_data_o` and `ifmap_data_o` (Col 0) appear without the diagonal staircase delay.

## Debug Signals
- `u_l1_ifmap.fifo_used`: Monitor to prevent L1 underflow.
- `u_l2_wgt.pingpong_sel_i`: Check if the CSU flips the cluster at the correct cycle.
- `ifmap_valid_o[15]`: Should toggle exactly 15 cycles after `ifmap_valid_o[0]`.
