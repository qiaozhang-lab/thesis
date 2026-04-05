# Hardware/Include/README

- - -
# Table of Contents
- [Hardware/Include/README](#hardwareincludereadme)
- [Table of Contents](#table-of-contents)
- [Basic Architectural Constants](#basic-architectural-constants)
  - [Overview](#overview)
  - [Core Responsibilities](#core-responsibilities)
  - [Usage](#usage)
- [Computational Unit Definitions](#computational-unit-definitions)
  - [Overview](#overview-1)
  - [Key Features](#key-features)
  - [Usage](#usage-1)
- [Memory Hierarchy Definitions](#memory-hierarchy-definitions)
  - [Overview](#overview-2)
  - [File Structure](#file-structure)
  - [Quick Start](#quick-start)
- [Control and Status Unit (CSU) Definitions](#control-and-status-unit-csu-definitions)
  - [Overview](#overview-3)
  - [Key Responsibilities](#key-responsibilities)
  - [Usage](#usage-2)

- - -
# Basic Architectural Constants

This directory contains the fundamental architectural definitions for the Systolic Array accelerator. The `def_basic.sv` file serves as the root configuration for the entire hardware project.

## Overview
The definitions provided here establish the core data types and physical dimensions of the hardware. Every other module in the RTL hierarchy, including memory, processing elements, and control logic, derives its parameters from this package.

## Core Responsibilities
- **Bit-Widths:** Standardizing word, half-word, and byte sizes.
- **Kernel Geometry:** Defining the limits of convolution support.
- **Array Scale:** Setting the physical width and height of the PE grid.

## Usage
This package is intended to be imported at the top of every design file to ensure consistency:
```systemverilog
`include "def_basic"

module processing_element (
    input logic [HALFWORD_W-1:0] data_in,
    // ...
);
```
- - -
# Computational Unit Definitions

This directory contains the SystemVerilog package definitions for the computational logic and arithmetic types used within the Systolic Array.

## Overview
`def_compute.sv` centralizes the configuration for the arithmetic operations. It bridges the gap between the physical hardware dimensions (defined in `def_basic.sv`) and the logical matrix operations performed by the accelerator.

## Key Features
- **Matrix Mapping:** Defines logical matrix dimensions mapped to the physical Processing Element (PE) grid.
- **Arithmetic Optimization:** Provides specialized types for Radix-4 Booth Encoding to support high-performance multiplication logic.
- **Type Safety:** Utilizes SystemVerilog `typedef enum` to ensure consistency across the multiplier and partial product generation stages.

## Usage
Import the package in any module performing arithmetic or matrix indexing:
```systemverilog
`include "def_compute"

module booth_encoder (
    input  logic [2:0] triplet,
    output BoothCodeType_t booth_code
);
```

- - -
# Memory Hierarchy Definitions

This directory contains the SystemVerilog package definitions for the memory subsystem of the Systolic Array accelerator. It serves as the centralized configuration file for all L1 and L2 storage parameters.

## Overview
The memory hierarchy is designed to support high-throughput data movement between the Global Buffer (L2) and the Processing Element (PE) array local scratchpads (L1). The configuration is fully parameterized to scale automatically with the systolic array dimensions defined in the base configuration.

## File Structure
- `def_memory.sv`: SystemVerilog package containing parameters for:
    - Bank counts and indexing widths.
    - L1 Scratchpad depths and widths.
    - L2 Global Buffer banking and addressing.

## Quick Start
To use these definitions in your RTL module, import the package:
```systemverilog
`include "def_memory"

module memory_controller (
    input logic [L1_IFMAP_AW-1:0] l1_addr,
    // ...
);
```
- - -
# Control and Status Unit (CSU) Definitions

This directory contains the definitions for the Control and Status Unit (CSU) of the Systolic Array accelerator. It defines the software-to-hardware interface through a centralized configuration structure.

## Overview
The `def_csu.sv` file defines the `csu_cfg_t` packed structure. This structure acts as the "Command Center" for the hardware, encapsulating all necessary parameters for task scheduling, memory management, and execution control.

## Key Responsibilities
- **Global Orchestration:** Managing start triggers, modes (CONV/FC), and pooling configurations.
- **Tiling Logic:** Defining dimensions for tiles, kernels, and iteration counts.
- **Memory Mapping:** Providing base addresses and strides for L2 buffers and external DRAM.
- **Hardware Abstraction:** Using masks and selectors to control physical bank clusters and ping-pong buffering.

## Usage
The structure is designed to be mapped directly to a CSR (Control Status Register) block, likely interfaced via AXI-Lite or APB.
```systemverilog
`include "def_csu.sv"

module csu_top (
    input  logic [31:0] pdata_in,
    output csu_cfg_t    current_cfg
);
```
