# Hardware/Compute/Simulation

---
# Table of Contents
- [Hardware/Compute/Simulation](#hardwarecomputesimulation)
- [Table of Contents](#table-of-contents)
- [Systolic PE Simulation \& Testing](#systolic-pe-simulation--testing)
  - [Testbench Architecture](#testbench-architecture)
    - [1. Multiplier Verification (`tb_multiplier.sv`)](#1-multiplier-verification-tb_multipliersv)
    - [2. PE Stream \& Backpressure Verification (`tb_conv_pe.sv`)](#2-pe-stream--backpressure-verification-tb_conv_pesv)
- [Heterogeneous PE Simulation \& Testing](#heterogeneous-pe-simulation--testing)
  - [Testbench Architecture](#testbench-architecture-1)
  - [Test Cases Covered](#test-cases-covered)
- [16x16 Heterogeneous Systolic Array Top Simulation \& Testing](#16x16-heterogeneous-systolic-array-top-simulation--testing)
  - [Overview](#overview)
  - [Matrix Capture Strategy](#matrix-capture-strategy)
  - [Test Cases Detailed](#test-cases-detailed)
    - [\[TC1\] Bias Preload \& Chain Integrity](#tc1-bias-preload--chain-integrity)
    - [\[TC2\] Heterogeneous FC Mode \& Clock Gating](#tc2-heterogeneous-fc-mode--clock-gating)
    - [\[TC3\] CONV Mode Systolic Wavefront](#tc3-conv-mode-systolic-wavefront)
- [De-skew FIFOs Simulation \& Testing](#de-skew-fifos-simulation--testing)
  - [Testbench Architecture](#testbench-architecture-2)
    - [1. Diagonal Wavefront Injection (`fork / join_none`)](#1-diagonal-wavefront-injection-fork--join_none)
    - [2. Data Formatting for Debugging](#2-data-formatting-for-debugging)
    - [3. Self-Checking Monitor](#3-self-checking-monitor)
- [Simulation \& Testing](#simulation--testing)
  - [Verification Strategy](#verification-strategy)
    - [1. Post-Processor Math Verification](#1-post-processor-math-verification)
    - [2. Pooling FSM Sequence Verification](#2-pooling-fsm-sequence-verification)
    - [3. Bypass \& Operand Isolation Check](#3-bypass--operand-isolation-check)
- [Compute Subsystem Top Simulation \& Testing](#compute-subsystem-top-simulation--testing)
  - [Verification Strategy](#verification-strategy-1)
  - [Test Cases Covered](#test-cases-covered-1)
    - [\[Test 1\] Standard CONV Execution](#test-1-standard-conv-execution)
    - [\[Test 2\] Back-to-Back CONV (Pipeline Flush Check)](#test-2-back-to-back-conv-pipeline-flush-check)
    - [\[Test 3\] Hot-Swap to FC Mode (Clock Gating)](#test-3-hot-swap-to-fc-mode-clock-gating)

---
# Systolic PE Simulation & Testing

## Testbench Architecture
The PE subsystem utilizes highly rigorous, randomized verification methodologies to ensure zero data loss under extreme backpressure.

### 1. Multiplier Verification (`tb_multiplier.sv`)
* Executes **10,000 randomized combinatorial tests**.
* Compares the output of the custom Booth-Wallace-CLA implementation against SystemVerilog's native signed multiplication operator (`golden = signed'(A) * signed'(B)`).
* Instantly terminates and dumps mismatch data if a single bit fails.

### 2. PE Stream & Backpressure Verification (`tb_conv_pe.sv`)
The PE testbench is a self-checking stream verification environment featuring:
* **Asynchronous Traffic Generators**: Four separate `fork/join` threads inject random delays into `din_west.valid`, `din_north.valid`, `dout_east.ready`, and `dout_south.ready`.
* **Queue-Based Scoreboarding**: Push/Pop queues (`q_east_expected`, `q_south_expected`) track exact data packets as they enter and leave the PE to guarantee no packets are dropped, duplicated, or corrupted by stalls.
* **Shadow Accumulator**: A reference MAC accumulator mirrors the PE's internal `acc_val`, strictly obeying the `valid`/`ready` handshake rules to verify computational accuracy.

---
# Heterogeneous PE Simulation & Testing

## Testbench Architecture
The testbench (`tb_fc_pe.sv`) is designed to verify the dual-mode nature of the PE, specifically focusing on the handshake masking edge-cases.

## Test Cases Covered

* **[TC1] Bias Preload**:
  * Asserts `preload_i` and feeds a 32-bit value.
  * Verifies the accumulator accurately latches the bias value, confirming the vertical daisy-chain is intact.
* **[TC2] CONV Mode (Systolic MAC & Propagation)**:
  * Drives `fc_mode = 0`. Feeds valid streams from West and North.
  * Verifies MAC addition (Bias + W*I).
  * Verifies that data is successfully forwarded to `dout_east` and `dout_south` on the subsequent clock cycle.
* **[TC3] FC Mode (Broadcast & Ready Masking)**:
  * **The Critical Test**: Drives `fc_mode = 1`.
  * Intentionally forces downstream `out_east.ready = 0` and `out_south.ready = 0` (simulating a sleeping/inactive array).
  * Intentionally provides NO data on `din_north` (valid = 0).
  * Feeds data via `broadcast_feature` and `din_west`.
  * **Verification**: Checks that the MAC *still fires correctly* (ignoring the downstream stalls) and verifies that `dout_east` and `dout_south` are strictly clamped to `0` to prove Operand Isolation works.

---
# 16x16 Heterogeneous Systolic Array Top Simulation & Testing

## Overview
The `tb_systolic_top.sv` serves as the final integration test for the entire 256-PE mesh. It verifies the heterogeneous architecture, the global clock gating logic, and the high-speed vertical daisy-chain results-draining mechanism.

## Matrix Capture Strategy
Because the design uses a **vertical daisy-chain drain**, we do not have a 256-wide output bus. Instead, results are shifted out row-by-row through the bottom of the columns.

The testbench implements a `drain_and_capture` task that:
1. Asserts `drain_en`.
2. Samples the 16-word `drain_out` bus for 16 consecutive cycles.
3. Reconstructs the 2D matrix into a local `captured_matrix[16][16]` array for mathematical comparison.

## Test Cases Detailed

### [TC1] Bias Preload & Chain Integrity
* **Goal**: Verify the serial-injection bias path.
* **Method**: Streams 16 unique bias values into the top of the columns.
* **Verification**: Immediately drains the array and checks if all 256 PEs correctly latched their respective row's bias value. This proves the "Preload-Priority" logic in every PE.

### [TC2] Heterogeneous FC Mode & Clock Gating
* **Goal**: Prove Column 0 computes while Columns 1-15 are idle/gated.
* **Method**:
    1. Enter `fc_mode`.
    2. Broadcast a feature to Column 0.
    3. Inject weights only into `din_west[0]` and `din_west[15]`.
* **Verification**: Checks that the MAC results appear **only** in Column 0, and that the rest of the array maintains its previously preloaded bias values (proving they were not disturbed by the FC operation).

### [TC3] CONV Mode Systolic Wavefront
* **Goal**: Verify 2D spatial alignment.
* **Method**: Injects a 2x2 sub-matrix of weights and activations into the top-left corner of the grid with a 1-cycle skew.
* **Verification**: Calculates the expected $W \times I$ product and verifies the 2D placement within the captured matrix.

---
# De-skew FIFOs Simulation & Testing

## Testbench Architecture
The testbench (`tb_deskew_fifo.sv`) uses multi-threading to accurately mimic the complex, overlapping diagonal outputs of a massive Systolic Array.

### 1. Diagonal Wavefront Injection (`fork / join_none`)
To simulate a real systolic array, the testbench dynamically spawns 16 independent concurrent threads.
* Thread $j$ explicitly waits for `j` clock cycles before injecting its valid data pulse.
* Each thread pushes 4 consecutive values (`NUM_WAVES = 4`), creating 4 overlapping, skewed 1D arrays entering the DUT.

### 2. Data Formatting for Debugging
Data is mathematically encoded as: `(Wave_Number * 100) + Column_Number`.
* Wave 1 at Column 5 = `105`.
* Wave 3 at Column 12 = `312`.
This allows instantaneous visual confirmation in the waveform viewer to ensure data hasn't shifted into the wrong spatial column.

### 3. Self-Checking Monitor
The output monitor waits for the single `dout_valid` flag to go high. When it does, it iterates through all 16 columns in that exact clock cycle and verifies that:
1. `dout_data[0] == 100`
2. `dout_data[15] == 115`
*(i.e., The entire wave has been perfectly flattened back into a dense 1D vector).*

---
# Simulation & Testing

## Verification Strategy
The post-compute pipeline requires verification of both arithmetic edge-cases and FSM state transitions.

### 1. Post-Processor Math Verification
* **Goal**: Verify signed arithmetic boundary conditions.
* **Method**: Inject large negative INT32 numbers. Verify `relu` clamps to `0`. Inject large positive numbers and apply various `shift_num_i` values. Verify that Arithmetic Shift Right (ASR) accurately preserves sign bits and truncates lower bits.

### 2. Pooling FSM Sequence Verification
* **Goal**: Verify the Odd/Even line buffer logic.
* **Method**:
  * Cycle 1 (Valid): Feed Row 0. Verify `valid_o == 0`.
  * Cycle 2 (Invalid): Wait. Verify state holds.
  * Cycle 3 (Valid): Feed Row 1. Verify `valid_o == 1` and output data correctly reflects the 2x2 spatial interaction of Row 0 and Row 1.

### 3. Bypass & Operand Isolation Check
* **Goal**: Prove power optimization.
* **Method**: Assert `pool_en_i = 0`. Inject random toggling data into `data_i`. Use a simulator assertion to verify that the internal `iso_data` and combinational `h_pool` nodes remain strictly `0`, preventing downstream logic gates from switching.

---
# Compute Subsystem Top Simulation & Testing

## Verification Strategy
The `tb_compute_top.sv` is a comprehensive "Stress Test" environment. It treats the module as a black box, verifying that raw inputs (Weights/IFMaps/Biases) transform into perfectly formatted L2 output vectors despite the complex, overlapping internal state machines.

## Test Cases Covered

### [Test 1] Standard CONV Execution
* **Goal**: Verify the entire forward-backward chain.
* **Method**: Preloads Bias=10. Fires a fully skewed 16x16 CONV wavefront (W=1, I=1). Triggers `drain_en` and captures the aligned output. Expected Output = $16 \times (1 \times 1) + 10 = 26$.

### [Test 2] Back-to-Back CONV (Pipeline Flush Check)
* **Goal**: Ensure the Accumulators correctly flush and accept new biases.
* **Method**: Immediately follows Test 1. Preloads Bias=-5. Fires CONV (W=2, I=3). Expected Output = $16 \times (2 \times 3) - 5 = 91$.

### [Test 3] Hot-Swap to FC Mode (Clock Gating)
* **Goal**: Test dynamic mode switching without resetting the chip.
* **Method**: Toggles `fc_mode = 1`. Injects a flat wavefront via `broadcast_feature`. Verifies that only Column 0 produces valid results, while Columns 1-15 remain gated and unaffected.

###[Test 4] Streaming Pooling Engine & Op-Isolation
* **Goal**: Verify dynamic down-sampling.
* **Method**: Re-enables CONV mode. Turns on `pool_en=1` and `shift_num=2`. Runs a 16x16 computation.
* **Verification**: Checks that `final_valid` pulses exactly 8 times (instead of 16), and the 16-wide array has been spatially down-sampled into an 8-wide array containing the expected scaled/pooled values.
