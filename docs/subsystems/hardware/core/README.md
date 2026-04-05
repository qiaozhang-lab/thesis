# Hardware/Core/README

- - -
# Table of Contents
- [Hardware/Core/README](#hardwarecorereadme)
- [Table of Contents](#table-of-contents)
- [Accelerator Core Top-Level Integration](#accelerator-core-top-level-integration)
  - [Overview](#overview)
  - [System Components](#system-components)
  - [Key Features](#key-features)

- - -
# Accelerator Core Top-Level Integration

## Overview
The `core_top.sv` is the primary integration layer of the systolic array accelerator. It synthesizes three major subsystems—**Control (CSU)**, **Storage (Memory)**, and **Execution (Compute)**—into a unified hardware entity.

The core is designed for high-performance deep learning inference, featuring a decoupled access-execute (DAE) architecture that allows for overlapped data movement and computation.

## System Components
1. **Control Subsystem (u_csu):** Manages the task state machine, address generation units (AGUs), and the CPU-accessible register file.
2. **Memory Subsystem (u_memory):** A two-tier (L1/L2) storage hierarchy with Ping-Pong buffers and systolic skew engines.
3. **Compute Subsystem (u_compute):** A 16x16 heterogeneous systolic array with integrated Post-Processing Units (PPU) for ReLU and Quantization.

## Key Features
- **Decoupled DMA:** Independent ports for filling global buffers (Ingress) and exporting results (Egress).
- **Flexible Precision:** 8-bit integer weights/activations with 32-bit internal accumulation.
- **Hardware Autonomy:** Once configured via CSRs, the core manages complex 3D convolutions and tiling autonomously.
- **Power Optimization:** Aggressive operand isolation and clock gating throughout the datapath.
