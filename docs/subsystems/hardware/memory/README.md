# Hardware/Memory/README

---
# Table of contents
- [Hardware/Memory/README](#hardwarememoryreadme)
- [Table of contents](#table-of-contents)
- [L1 IFMap Buffer \& Wavefront Generator](#l1-ifmap-buffer--wavefront-generator)
  - [Overview](#overview)
  - [Key Capabilities](#key-capabilities)
  - [File Information](#file-information)
- [L1 Bias Buffer](#l1-bias-buffer)
  - [Overview](#overview-1)
  - [Key Features](#key-features)
- [L1 Weight Buffer \& Skew Engine](#l1-weight-buffer--skew-engine)
  - [Overview](#overview-2)
  - [Key Features](#key-features-1)
  - [Dependencies](#dependencies)
- [L2 Global Bias Buffer](#l2-global-bias-buffer)
  - [Overview](#overview-3)
  - [Key Features](#key-features-2)
  - [Hardware Hierarchy](#hardware-hierarchy)
- [L2 Global IFMap Buffer](#l2-global-ifmap-buffer)
  - [Overview](#overview-4)
  - [Functional Summary](#functional-summary)
  - [Usage](#usage)
- [L2 OFMap Normalization Scratchpad](#l2-ofmap-normalization-scratchpad)
  - [Overview](#overview-5)
  - [Key Features](#key-features-3)
  - [Files](#files)
- [L2 Global Weight Buffer](#l2-global-weight-buffer)
  - [Overview](#overview-6)
  - [Key Features](#key-features-4)
  - [Sub-Modules](#sub-modules)
- [Integrated Memory Subsystem](#integrated-memory-subsystem)
  - [Overview](#overview-7)
  - [Architectural Hierarchy](#architectural-hierarchy)
  - [Key Sub-Modules](#key-sub-modules)
  - [Build Dependencies](#build-dependencies)


---
# L1 IFMap Buffer & Wavefront Generator

The L1 Input Feature Map (IFMap) Buffer is a critical protocol-bridging module that sits between the Global L2 SRAM and the Systolic Array. It transforms raw memory vectors into the specific temporal and spatial patterns required for high-performance Deep Learning acceleration.

## Overview
Convolutional Neural Networks (CNNs) require sliding window data access. This module automates the $K \times K$ window extraction and applies the necessary "staircase" (diagonal) delays required by systolic architectures.

## Key Capabilities
- **Elastic FWFT FIFO:** Hides L2 read latency and manages data reuse via window backtracking.
- **Wavefront Generation:** Automatically skews data across the horizontal axis of the PE array.
- **FC-Bypass:** Optimized data path for Fully Connected layers to maximize efficiency and minimize power.
- **Operand Isolation:** Bitmask-driven gating to prevent unused columns from toggling.

## File Information
- **Location:** `/thesis/hardware/rtl/compute/protocol/l1memory_ifmap_buffer.sv`
- **Dependencies:** `def_basic.sv`, `def_memory.sv`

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
The `l1memory_weight_buffer` is a specialized storage and protocol unit designed to feed weights from the L2 Global Buffer into the Systolic Array. It combines a First-Word Fall-Through (FWFT) FIFO with a diagonal skew engine.

## Key Features
- **Zero-Latency Read:** Uses an asynchronous FWFT read-out to expose the head of the FIFO immediately.
- **Systolic Wavefront Generation:** Automatically applies a diagonal delay line (0 to 15 cycles) to align weights with the systolic dataflow.
- **FC Mode Support:** Dedicated bypass path for layers not requiring spatial skewing.
- **Power Optimized:** Integrated operand isolation (masking) to prevent toggle propagation into the PE array.

## Dependencies
- `def_basic.sv`: System-wide data widths.
- `def_memory.sv`: L1 Depth and Width configurations.

- - -
# L2 Global Bias Buffer

## Overview
The `l2memory_bias_buffer` serves as the high-capacity on-chip reservoir for 32-bit bias values. It bridges the gap between narrow external memory (DRAM) and the wide parallel requirements of the Systolic Array.

## Key Features
- **Double Buffering (Ping-Pong):** Eliminates structural hazards by allowing the DMA to load data for "Tile N+1" while the accelerator computes "Tile N".
- **Vectorized Output:** Provides 512 bits (16 banks x 32 bits) of bias data per clock cycle.
- **Independent DMA Access:** Simplified scalar write interface for easy integration with standard SoC interconnects (e.g., AXI-Lite).

## Hardware Hierarchy
- **Level:** L2 (Global Buffer)
- **Word Width:** 32-bit (`WORD_W`)
- **Bank Count:** 16 (`L2_BIAS_BANK`)

- - -
# L2 Global IFMap Buffer

## Overview
The `l2memory_ifmap_buffer` is the primary global storage for Input Feature Maps (IFMap). It provides a vectorized interface to the compute engine while allowing the DMA to refresh data in the background via a Ping-Pong mechanism.

## Functional Summary
1. **Double Buffering:** Seamlessly switch between two memory clusters to hide DMA latency.
2. **Vector Read/Write:** Supports reading and writing full horizontal feature rows in a single cycle.
3. **Power Masking:** Includes a per-bank isolation mask to shut down inactive memory components.
4. **Timing Optimized:** Fully registered output for reliable system integration.

## Usage
This module is typically instantiated once in the top-level memory subsystem and controlled by the Address Generation Unit (AGU) and the Central Control Unit (CSU).

- - -
# L2 OFMap Normalization Scratchpad

## Overview
The `l2memory_ofmap_buffer` is a specialized double-buffering scratchpad designed to reassemble results from the Systolic Array. It serves as the bridge between the high-speed compute engine and downstream units like Pooling or DMA engines.

## Key Features
- **Spatial Normalization:** Provides a storage structure to turn the temporal stream of systolic results back into a spatial grid.
- **Double Buffering (Ping-Pong):** Decouples the compute stage from the memory write-back stage, allowing for overlapped execution.
- **Energy Efficiency:** Implements per-bank write masking to minimize toggling in inactive columns.
- **Timing Robustness:** Registered output paths to support high-frequency system integration.

## Files
- `l2memory_ofmap_buffer.sv`: Main RTL implementation.

- - -
# L2 Global Weight Buffer

## Overview
The `l2memory_weight_buffer` is the primary global storage for weight kernels. It utilizes a Double-Buffering (Ping-Pong) architecture to allow the accelerator to perform continuous computation while simultaneously fetching new weight tiles from external DRAM.

## Key Features
- **Ping-Pong Decoupling:** Separates the DMA loading process from the AGU streaming process.
- **Operand Isolation:** Row-level masking to reduce dynamic power in the compute core.
- **Timing Optimized:** Fully registered read-path for high-frequency operation.
- **High Bandwidth:** Vectorized 128-bit (16x8-bit) read/write capability per cycle.

## Sub-Modules
- **ping_ram / pong_ram:** Symmetric SRAM clusters for weight storage.

- - -
# Integrated Memory Subsystem

## Overview
`memory_top.sv` is the centralized memory management unit of the accelerator. It encapsulates the complete memory hierarchy, from the high-capacity Global Buffers (L2) to the cycle-accurate Wavefront Generators (L1).

## Architectural Hierarchy
1. **L2 Layer (Global Buffers):** Large SRAM clusters used for double-buffering. They interface with the System DMA to hide DRAM latency.
2. **L1 Layer (Local Buffers):** High-speed logic blocks (FIFOs, Skew Engines) that translate raw data into the "staircase" temporal pattern required by the Systolic Array.

## Key Sub-Modules
- **IFMap Path:** `l2_ifmap` -> `l1_ifmap` (Supports sliding windows and horizontal skew).
- **Weight Path:** `l2_weight` -> `l1_weight` (Supports weight stationary and vertical skew).
- **Bias Path:** `l2_bias` -> `l1_bias` (Supports parallel-to-serial conversion).
- **OFMap Path:** `l2_ofmap` (Scratchpad for spatial reassembly of results).

## Build Dependencies
- `def_basic.sv`, `def_memory.sv`
- All sub-modules located in `rtl/memory/l1memory/` and `rtl/memory/l2memory/`.
