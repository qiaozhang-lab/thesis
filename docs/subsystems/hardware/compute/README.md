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
  - [Key Features](#key-features-5)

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

## Overview
The `systolic_top` is the computational heart of the AI Accelerator. It instantiates a 16x16 2D mesh of Processing Elements (PEs) designed to execute highly parallel Multiply-Accumulate (MAC) operations for Convolutional Neural Networks (CNNs) and Fully Connected (FC) networks.

This design introduces a **Heterogeneous Architecture**:
Instead of treating all PEs identically, the array is specialized. Column 0 uses a distinct `fc_pe` to handle 1D broadcast features for FC layers, while Columns 1–15 use standard `conv_pe`s. To maximize energy efficiency, Columns 1–15 are physically decoupled from the clock tree during FC operations using an integrated Clock Gating cell.

## Key Features
* **Heterogeneous Grid**: Seamless support for both 2D wavefront computations (CONV) and 1D vector-matrix multiplications (FC) on the same fabric.
* **Integrated Clock Gating (ICG)**: Unused columns are strictly clock-gated during FC mode, slashing dynamic power consumption.
* **Vertical Daisy-Chain Preload/Drain**: Eliminates traditional, routing-heavy 2D multiplexer trees. Biases are shifted down serially (1D-to-2D distribution), and 32-bit results are drained downwards through a localized shift-register paradigm.
* **Robust Stream Interconnects**: Every PE-to-PE connection uses a fully valid/ready handshaked `stream_if`, guaranteeing zero data corruption even under extreme array-wide backpressure.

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
The `compute_top` is the highest-level wrapper for the entire Neural Network execution engine. It integrates the 16x16 Heterogeneous Systolic Array with the complete "Write-Back" post-processing pipeline.

By taking in raw 8-bit IFMaps and Weights from the L1 Memory Buffers, it handles the entire lifecycle of a Neural Network layer: MAC computation, hardware Clock Gating, Bias injection, ReLU activation, INT32-to-INT8 Quantization, diagonal wavefront De-skewing, and 2x2 Streaming Pooling.

## Key Features
* **End-to-End Datapath**: Seamlessly integrates `systolic_top`, `post_process` (PPU), `deskew_fifo`, and `streaming_pool`.
* **Parallel-to-Serial Bias FSM**: Converts a dense 512-bit wide bias vector into a 16-cycle serial stream, drastically reducing the physical routing congestion into the systolic grid.
* **Diagonal Draining Engine**: Automatically staggers the `drain_en` signal across the 16 columns to perfectly match the natural diagonal finishing time of the systolic array wavefront.
* **Hot-Swappable Modes**: Can dynamically switch between 2D CONV modes, 1D FC modes, and various Pooling/Quantization modes without resetting the entire chip.
