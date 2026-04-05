# Hardware/Compute/Architecture

---
# Table of Contents
- [Hardware/Compute/Architecture](#hardwarecomputearchitecture)
- [Table of Contents](#table-of-contents)
- [Systolic Processing Element (PE) \& Multiplier](#systolic-processing-element-pe--multiplier)
  - [Overview](#overview)
  - [Key Features](#key-features)
- [Heterogeneous Processing Element (FC-PE)](#heterogeneous-processing-element-fc-pe)
  - [Overview](#overview-1)
  - [Key Features](#key-features-1)
- [16x16 Heterogeneous Systolic Array Top](#16x16-heterogeneous-systolic-array-top)
  - [Overview](#overview-2)
  - [Key Features](#key-features-2)
- [De-skew FIFOs (Wavefront Aligner)](#de-skew-fifos-wavefront-aligner)
  - [Overview](#overview-3)
  - [Key Features](#key-features-3)
- [Post-Processing \& Streaming Pooling Engine](#post-processing--streaming-pooling-engine)
  - [Overview](#overview-4)
  - [Key Features](#key-features-4)
- [Compute Subsystem Top (The Ultimate Compute Engine)](#compute-subsystem-top-the-ultimate-compute-engine)
  - [Overview](#overview-5)
  - [Sub-Modules](#sub-modules)
  - [Dataflow Summary](#dataflow-summary)

---
# Systolic Processing Element (PE) & Multiplier

## Overview
The **Convolutional Processing Element (`conv_pe`)** is the fundamental computational workhorse of the 2D Systolic Array. It performs highly optimized Multiply-Accumulate (MAC) operations while managing the synchronized flow of data across the array grid.

This subsystem also includes a highly optimized, low-latency combinational **Multiplier**, implemented using a Radix-4 Booth Encoder, a Wallace Tree compressor, and a 16-bit Carry-Lookahead Adder (CLA).

## Key Features
* **Synchronized Stream Handshaking**: Uses robust `valid`/`ready` handshaking (`stream_if`) for both North-South and West-East data propagation. The MAC only fires when *both* operands are available and *both* downstream paths are ready.
* **0-Routing-Overhead Preload/Drain**: Cleverly reuses the same vertical daisy-chain routing (`drain_in_i` / `drain_out_o`) for two distinct phases: preloading the initial Bias values, and draining the final accumulated results.
* **Optimized Hardware Multiplier**: Replaces standard `*` operators with a custom-built, area-delay optimized Booth-Wallace-CLA multiplier tailored for 8-bit signed integer Neural Network quantization.

---
# Heterogeneous Processing Element (FC-PE)

## Overview
The **FC-PE** is a specialized, heterogeneous Processing Element deployed exclusively in **Column 0** (the leftmost column) of the 2D Systolic Array.

While it retains full backward compatibility with the standard `conv_pe` to support 2D Convolutional (CONV) layers, it features a dedicated datapath for **Fully Connected (FC) layers**. In FC mode, Neural Network topologies change from 2D spatial sliding windows to 1D Vector-Matrix Multiplications. This PE supports a global broadcast bus to ingest features instantly, bypassing the column-by-column systolic shift.

## Key Features
* **Dual-Mode Execution**: Seamlessly switches between 2D Systolic Propagation (CONV) and 1D Broadcast Execution (FC).
* **Broadcast Feature Bus**: Utilizes a dedicated combinational bus to receive input features in FC mode, bypassing the standard `din_north` stream.
* **Deadlock Immunity (Ready-Masking)**: Intelligently masks downstream `ready` signals in FC mode. This prevents active Column 0 PEs from being deadlocked by inactive/power-gated PEs in Columns 1 to N.
* **Zero-Overhead Operand Isolation**: Automatically stops forwarding data East and South during FC mode, saving dynamic power in the unused portions of the systolic array.
* **Unified Preload/Drain**: Inherits the unified vertical daisy-chain from the standard PE for Bias preloading and result draining.

---
# 16x16 Heterogeneous Systolic Array Top

This directory contains the top-level implementation of the Systolic Array accelerator. It integrates multiple Processing Elements (PEs) into a high-performance grid optimized for both Convolutional (CONV) and Fully-Connected (FC) neural network layers.

## Overview
The `systolic_top` module implements a $16 \times 16$ grid with a **heterogeneous architecture**. Unlike traditional homogeneous arrays, this design features specialized PEs in the first column to handle FC-specific data broadcasting, while the remaining columns are optimized for power-efficient convolution.

## Key Features
- **Heterogeneous PE Design:**
    - Column 0: Hybrid PEs (`fc_pe`) supporting FC/CONV modes.
    - Columns 1-15: Streamlined PEs (`conv_pe`) for CONV-only operations.
- **Power Management:** Fine-grained clock gating for the CONV-only columns during FC mode.
- **Vertical Daisy-Chain:** Integrated 32-bit path for high-speed result draining and serial bias injection.
- **Standardized Streaming:** Utilizes `stream_if` (valid/ready handshaking) for all inter-PE communication.

---
# De-skew FIFOs (Wavefront Aligner)

## Overview
The **De-skew FIFO** is a critical post-processing module located at the bottom (output edge) of the 2D Systolic Array.

Because a Systolic Array operates using diagonal spatio-temporal wavefronts, the accumulated results do not emerge simultaneously. Instead, Column 0 finishes its computation first, followed by Column 1 one cycle later, up to Column $N-1$, which finishes $N-1$ cycles later.

If this diagonal output is sent directly to the L2 SRAM or a Pooling Engine, the memory controller would be overwhelmed handling fragmented, unaligned data. The De-skew FIFO applies an inverse delay matrix to realign the skewed wavefronts back into dense, flat 1D vectors that can be safely written to memory in a single clock cycle.

## Key Features
* **Inverse Triangular Delay**: Perfectly reverses the input skew by applying $D_j = N - 1 - j$ clock cycles of delay to column $j$.
* **Dense Vector Reconstruction**: Transforms staggered 1-word-per-cycle outputs into a synchronized 16-word wide parallel vector.
* **Unified Output Handshake**: Reduces 16 independent `valid` signals down to a single global `valid` strobe, radically simplifying downstream AXI-Stream/Memory Write interfaces.

---
# Post-Processing & Streaming Pooling Engine

## Overview
The **Post-Processing and Pooling Subsystem** forms the "Write-Back" datapath of the AI Accelerator.

When 32-bit accumulated results exit the De-skew FIFOs, they must be formatted, activated, quantized, and optionally down-sampled before being written back to the L2 SRAM as 8-bit Output Feature Maps (OFMaps).

This subsystem is highly modular and stream-oriented, applying on-the-fly mathematical transformations at full array throughput (zero pipeline stalls).

## Key Features
* **Configurable Post-Processing**: Includes optional hardware ReLU activation and a Scaling (Quantization) unit to compress 32-bit MAC results back to 8-bit integers.
* **On-the-fly 2x2 Pooling**: A streaming engine that performs both Max and Average pooling without needing to write intermediate rows to L2 memory.
* **Line Buffer Architecture**: Uses an internal Odd/Even row state machine to perform vertical pooling over streaming wavefronts.
* **Operand Isolation**: Bypassed logic (e.g., when pooling is disabled) is heavily isolated using input clamping to prevent adder/comparator toggling and drastically reduce dynamic power.

---
# Compute Subsystem Top (The Ultimate Compute Engine)

## Overview
The `compute_top` module is the top-level entity for the arithmetic heart of the accelerator. It encapsulates the $16 \times 16$ systolic array and all the necessary logic to transform raw partial sums into finalized, quantized feature maps.

## Sub-Modules
- **systolic_top:** The $16 \times 16$ PE grid.
- **post_process:** Combinational ReLU and Scaling unit.
- **deskew_fifo:** Temporal alignment buffer for systolic outputs.

## Dataflow Summary
1. **Load:** Biases are shifted in serially (16 cycles).
2. **Execute:** IFMaps and Weights are streamed in via West/North ports.
3. **Drain:** Results are shifted out vertically (triggered by `drain_en_i`).
4. **Finalize:** Results are deskewed and presented as a synchronized 16-word vector.
