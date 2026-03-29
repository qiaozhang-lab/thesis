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
- [Simulation \& Testing](#simulation--testing)
  - [Testbench Architecture](#testbench-architecture-2)
    - [Visual Wavefront Verification (`run_tile_wavefront`)](#visual-wavefront-verification-run_tile_wavefront)
    - [Test Cases Covered](#test-cases-covered-2)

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
# Simulation & Testing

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
