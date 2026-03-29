# Hardware/Memory/Development

---
# Table of Contents
- [Hardware/Memory/Development](#hardwarememorydevelopment)
- [Table of Contents](#table-of-contents)
- [L1 Memory IFMAP Buffer Developer \& Integrator Guide](#l1-memory-ifmap-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls)
    - [1. The Power-of-2 FIFO Depth Rule](#1-the-power-of-2-fifo-depth-rule)
    - [2. The Ghost Pointer Trap (`reload_i`)](#2-the-ghost-pointer-trap-reload_i)
    - [3. 0-Cycle Combinational Pop in FC Mode](#3-0-cycle-combinational-pop-in-fc-mode)
    - [4. L2 Padding Requirement](#4-l2-padding-requirement)
- [L1 Memory Bias Buffer Developer \& Integrator Guide](#l1-memory-bias-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-1)
    - [1. The Power-of-2 FIFO Depth Rule](#1-the-power-of-2-fifo-depth-rule-1)
    - [2. FWFT Timing (0-Cycle Pop)](#2-fwft-timing-0-cycle-pop)
    - [3. Write Mask vs Read Mask Interactions](#3-write-mask-vs-read-mask-interactions)
- [L1 Memory Weight Buffer Developer \& Integrator Guide](#l1-memory-weight-buffer-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls-2)
    - [1. Handling `almost_full_o` Correctly](#1-handling-almost_full_o-correctly)
    - [2. Latency Mismatches (FC Mode vs CONV Mode)](#2-latency-mismatches-fc-mode-vs-conv-mode)
    - [3. Ghost Data Across Tiles (`reload_i`)](#3-ghost-data-across-tiles-reload_i)

---
# L1 Memory IFMAP Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

If you are modifying or integrating this IP, you **must** adhere to the following rules:

### 1. The Power-of-2 FIFO Depth Rule
**Rule:** `L1_IFMAP_DEPTH` **must** be a power of 2 (e.g., 16, 32, 64).
**Why:** The FIFO capacity logic `assign fifo_used = wr_ptr - win_start_ptr;` relies on *unsigned Two's Complement modulo overflow*. The pointers (`L1_IFMAP_AW` bits) naturally roll over at power-of-2 boundaries. If you set the depth to a non-power-of-2 (like 20), the math will break when the pointer resets, causing silent data corruption.

### 2. The Ghost Pointer Trap (`reload_i`)
**Rule:** You must strobe `reload_i` high for 1 clock cycle before starting a new layer, switching tiles, or switching channel blocks.
**Why:** Because of pointer backtracking, `win_start_ptr` tracks the spatial coordinate. When switching to a totally new task, this pointer contains "dirty" addresses from the previous task. `reload_i` safely resets all internal pointers to `0`.

### 3. 0-Cycle Combinational Pop in FC Mode
**Rule:** In FC Mode, data appears on `ifmap_data_o` on the *exact same cycle* that `pop_i` is asserted.
**Why:** FC Mode utilizes the First-Word Fall-Through (FWFT) combinational path to bypass the FSM. Do not wait for the next clock edge to sample the output, or you will drop the first data word.

### 4. L2 Padding Requirement
The L2 SRAM controller must pad the 1D input row with `K_w - 1` extra pixels. For a 16-bank array using a 3x3 kernel, L2 must fetch and push $16 + 3 - 1 = 18$ pixels concurrently so the FSM has enough data to perform the horizontal sliding window.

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
# L1 Memory Weight Buffer Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Handling `almost_full_o` Correctly
**Rule:** The upstream L2 DMA must monitor `l1_weight_almost_full_o`, **not** a hard `full` signal.
**Why:** Standard FIFOs assert `full` when zero slots remain, meaning any in-flight data in the SRAM pipeline will cause an overflow and be permanently lost. This module asserts `almost_full` when 2 slots remain. The L2 Controller must respond to this flag immediately, ensuring a maximum of 2 in-flight beats arrive after the flag goes high.

### 2. Latency Mismatches (FC Mode vs CONV Mode)
**Rule:** Downstream logic must be aware of the operational latency switch.
* **FC Mode (`fc_mode_i = 1`)**: Has **0-cycle latency** relative to `pop_i`. Data flows combinatorially from the FWFT read pointer straight to `weight_data_o`.
* **CONV Mode (`fc_mode_i = 0`)**: Has a **1-cycle base latency** (due to `head_stage`), plus an additional $i$-cycle latency for row $i$ (due to `sr_data`).

### 3. Ghost Data Across Tiles (`reload_i`)
**Rule:** You must strobe `reload_i` between completely different hardware tiles or network layers.
**Why:** The Skew Engine contains up to 15 stages of delay registers. If you finish computing Tile 1 and immediately start Tile 2 without flushing, the "tail" of Tile 1's skewed weights will bleed into Tile 2's calculations. `reload_i` safely wipes the FIFO and zeros out the entire Skew Engine pipeline.
