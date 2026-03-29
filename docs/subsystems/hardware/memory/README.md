# Hardware/Memory/README

---
# Table of contents
- [Hardware/Memory/README](#hardwarememoryreadme)
- [Table of contents](#table-of-contents)
- [L1 IFMap Buffer \& Wavefront Generator](#l1-ifmap-buffer--wavefront-generator)
  - [Overview](#overview)
  - [Key Features](#key-features)
- [L1 Bias Buffer](#l1-bias-buffer)
  - [Overview](#overview-1)
  - [Key Features](#key-features-1)
- [L1 Weight Buffer \& Skew Engine](#l1-weight-buffer--skew-engine)
  - [Overview](#overview-2)
  - [Key Features](#key-features-2)


---
# L1 IFMap Buffer & Wavefront Generator

## Overview
The **L1 IFMap Buffer** is a highly optimized memory controller and data-formatting engine designed for AI accelerators, specifically targeting 2D Systolic Arrays. It acts as the critical bridge between the wide L2 SRAM and the highly constrained Compute Array.

In Convolutional Neural Networks (CNNs), the compute array requires data in specific sliding-window patterns with staggered temporal delays (diagonal wavefronts). This module absorbs the wide, flat data from L2 and dynamically reshapes it, supporting both **CONV (Convolutional)** and **FC (Fully Connected)** layers with zero-bubble pipeline latency.

## Key Features
* **FWFT Elastic FIFO**: Absorbs L2 read latency with a First-Word Fall-Through design for 0-cycle read delays.
* **Smart Pointer Backtracking**: Natively supports 2D spatial sliding windows by seamlessly backtracking read pointers, maximizing data reuse without re-fetching from L2.
* **Serializing FSM**: Converts 1D wide memory fetches into KxK 2D sliding windows on the fly.
* **Diagonal Skew Engine**: Hardware delay lines generate the staggered "staircase" data arrival required by Systolic Array MACs.
* **FC Bypass & Operand Isolation**: A dedicated ultra-low-latency scalar path for FC layers. Unused columns are strictly clamped to `0` to eliminate downstream dynamic power waste (glitch blocking).

---
# L1 Bias Buffer

## Overview
The **L1 Bias Buffer** is a highly efficient, power-aware Masked Prefetch Vector FIFO designed for AI accelerators. It serves as the local L1 memory for Bias values, bridging the wide L2 SRAM and the Compute Top (Systolic Array).

Unlike input feature maps, bias values for a Convolutional or FC layer are 1D vectors applied across the output channels (height) of the array. This buffer ensures these vectors are pre-fetched, synchronized, and securely masked before entering the multiply-accumulate (MAC) pipeline.

## Key Features
* **FWFT Elastic FIFO**: First-Word Fall-Through design ensures zero-latency data availability for the Compute Top.
* **Unified Pointer Synchronization**: Uses a single set of read/write pointers to move the entire 16-channel bias vector in lockstep, guaranteeing perfect spatial synchronization across the array height.
* **Per-Channel Write Masking**: Safely handles edge cases where neural network layers have fewer output channels than the physical array height (e.g., a 10-channel layer on a 16-channel array) by writing pure `0`s to unused memory slots.
* **Output Operand Isolation**: Dynamically forces disabled channels to `0` using a preload mask. This completely eliminates downstream combinational toggling, saving significant dynamic power in the compute array.

---
# L1 Weight Buffer & Skew Engine

## Overview
The **L1 Weight Buffer** is a specialized memory controller designed to feed weight (filter) parameters into the 2D Systolic Array Compute Top.

Unlike standard memory FIFOs, feeding a Systolic Array requires precise spatio-temporal alignment. This module performs two critical functions:
1. **Latency Hiding**: Uses an elastic FIFO with an `almost_full` throttling mechanism to absorb L2 SRAM read latencies smoothly without dropping data.
2. **Wavefront Generation**: Uses a hardware Skew Engine to shape the dense, parallel weight vectors into a staggered, diagonal "staircase" wavefront, ensuring that weights arrive at the exact cycle their corresponding input feature maps reach the MAC units.

## Key Features
* **Elastic FWFT FIFO**: First-Word Fall-Through design ensures zero-bubble read latency.
* **AGU Throttling (`almost_full`)**: Intelligently alerts the L2 Address Generation Unit (AGU) to pause fetching when only 2 slots remain, accounting for in-flight pipeline data.
* **Diagonal Skew Engine**: Triangular delay registers generate a perfect $N$-cycle staggered wavefront for $N$ channels.
* **FC Mode Bypass**: Instantly bypasses the skew engine for Fully Connected layers, providing flat, scalar-like data delivery.
* **Operand Isolation**: Masks disabled weight rows to strictly `0`, ensuring downstream multiplier inputs remain static to save dynamic power.
