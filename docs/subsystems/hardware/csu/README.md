# Hardware/CSU/README

---
# Table of Contents
- [Hardware/CSU/README](#hardwarecsureadme)
- [Table of Contents](#table-of-contents)
- [# Bias Address Generation Unit (AGU)](#-bias-address-generation-unit-agu)
  - [Overview](#overview)
  - [Key Responsibilities](#key-responsibilities)
  - [Execution Flow](#execution-flow)
- [Barrier-Aware IFMap AGU (Address Generation Unit)](#barrier-aware-ifmap-agu-address-generation-unit)
  - [Overview](#overview-1)
  - [Key Features](#key-features)
  - [File Information](#file-information)
- [Barrier-Aware Weight AGU (Address Generation Unit)](#barrier-aware-weight-agu-address-generation-unit)
  - [Overview](#overview-2)
  - [Key Features](#key-features-1)
  - [File Information](#file-information-1)
- [Level-1 Write-Back AGU (to Buffer)](#level-1-write-back-agu-to-buffer)
  - [Overview](#overview-3)
  - [Core Functionality](#core-functionality)
  - [Usage](#usage)
- [Dynamic 2x2 Spatial Pooling Unit](#dynamic-2x2-spatial-pooling-unit)
  - [Overview](#overview-4)
  - [Functional Summary](#functional-summary)
  - [Operating Modes](#operating-modes)
  - [Usage](#usage-1)
- [External Write-Back AGU (Level-3)](#external-write-back-agu-level-3)
  - [Overview](#overview-5)
  - [Key Features](#key-features-2)
  - [Files](#files)
- [CSU Central Register File](#csu-central-register-file)
  - [Overview](#overview-6)
  - [Key Features](#key-features-3)
  - [Integration](#integration)
- [CSU Central Finite State Machine (FSM)](#csu-central-finite-state-machine-fsm)
  - [Overview](#overview-7)
  - [Key Responsibilities](#key-responsibilities-1)
  - [Usage](#usage-2)
- [CSU Top-Level Integration](#csu-top-level-integration)
  - [Overview](#overview-8)
  - [Sub-Module Hierarchy](#sub-module-hierarchy)
  - [Functional Scope](#functional-scope)

---
# # Bias Address Generation Unit (AGU)

## Overview
The `csu_agu_bias.sv` module is a specialized controller responsible for orchestrating the transfer of bias vectors from the L2 Global Buffer to the L1 Local Buffer. It provides an atomic "Fetch" abstraction to the main Control Unit.

## Key Responsibilities
- **Atomic Transfer:** Moves exactly one 512-bit bias vector (16 banks x 32 bits) per trigger.
- **Flow Control:** Respects backpressure from the L1 Local Buffer.
- **Protocol Bridging:** Synchronizes the L2 read and L1 push strobes.

## Execution Flow
1. CSU drives the base address and pulses `bias_fetch_start_i`.
2. AGU enters `ST_FETCH` state.
3. Once L1 is not full, AGU pulses the memory strobes and signals `bias_fetch_done_o`.
4. AGU returns to `IDLE`.

- - -
# Barrier-Aware IFMap AGU (Address Generation Unit)

## Overview
The `csu_agu_ifmap.sv` is a specialized DMA-like engine within the Control & Status Unit (CSU). Its primary responsibility is generating cycle-accurate read addresses for the L2 Global IFMap Buffer to feed the L1 Local Buffers.

## Key Features
- **Multi-Mode Support:** Automatically handles Fully Connected (FC), 2D Convolution (Single-IC), and 3D Convolution (Multi-IC) addressing logic.
- **Intelligent Backtracking:** In 2D Conv mode, it fetches the full kernel height for the first window and then switches to single-row "sliding" fetches to minimize memory bandwidth.
- **Input Channel (IC) Barrier:** Implements a hardware synchronization barrier for 3D convolutions, ensuring the AGU and Compute Engine remain in lock-step across different input channels.
- **Flow Control:** Integrated backpressure handling from the L1 FIFO (`almost_full`).

## File Information
- **Location:** `/thesis/hardware/rtl/csu/agu_l2/csu_agu_ifmap.sv`
- **Dependencies:** `def_basic.sv`, `def_memory.sv`

- - -
# Barrier-Aware Weight AGU (Address Generation Unit)

## Overview
The `csu_agu_weight.sv` module is a specialized DMA engine within the Control & Status Unit (CSU). Its primary role is to stream kernel weights from the Global L2 Weight Buffer into the L1 Weight Buffer. It is designed to work within a **Decoupled Access-Execute (DAE)** framework, ensuring that weight fetching stays synchronized with the computation of 3D convolution layers.

## Key Features
- **IC Boundary Barrier:** A hardware synchronization mechanism that prevents the AGU from over-fetching weights for future input channels until the computation of the current channel is finalized.
- **Linear Addressing:** Optimized for high-bandwidth SRAM bursts by generating continuous, incremental addresses.
- **Flow Control:** Integrated backpressure handling using the L1 `almost_full` signal to prevent FIFO overflows.
- **Task Autonomy:** Once triggered by the CSU, the AGU autonomously manages the entire tile's weight fetching sequence.

## File Information
- **Location:** `/thesis/hardware/rtl/csu/csu_agu_weight.sv`
- **Dependencies:** `def_basic.sv`, `def_memory.sv`

- - -
# Level-1 Write-Back AGU (to Buffer)

## Overview
The `csu_wb_agu_to_buf.sv` module is a specialized address generator responsible for "Normalizing" results as they exit the Compute Subsystem. It translates the temporal sequence of the systolic array drain into the spatial organization of the L2 OFMap Buffer.

## Core Functionality
- **Spatial Restoration:** Reverses the systolic draining order so that the feature map is stored correctly (Top-to-Bottom).
- **Strobe Alignment:** Synchronizes with the Deskew FIFO valid signals.
- **Tile Completion Tracking:** Monitors the row count to ensure a clean hand-off for the next Ping-Pong buffer cycle.

## Usage
This module is instantiated within the CSU (Control & Status Unit) and manages the `Write` port of the L2 OFMap Scratchpad.

- - -
# Dynamic 2x2 Spatial Pooling Unit

## Overview
The `csu_pooling_unit` provides spatial downsampling for the Systolic Array's output. It supports both **Max Pooling** (common in classification) and **Average Pooling** (common in ResNet-style architectures).

## Functional Summary
- **Input:** 16-pixel wide rows from the OFMap scratchpad.
- **Output:** 8-pixel wide pooled rows.
- **Algorithm:** Supports 2x2 spatial reduction across even and odd row pairs.
- **Flexibility:** Handles dynamic tile sizes for edge-case feature maps.

## Operating Modes
- **Mode 0 (MAX):** Selects the maximum value in each 2x2 window.
- **Mode 1 (AVG):** Calculates the average value in each 2x2 window.

## Usage
Triggered by the CSU Top FSM after a compute tile is finalized in the OFMap L2 buffer.


- - -
# External Write-Back AGU (Level-3)

## Overview
The `csu_wb_agu_to_ext.sv` module is the final stage of the write-back pipeline. It bridges the on-chip L2 OFMap scratchpad and the system-level DMA controller. Its primary purpose is to calculate precise DRAM physical addresses for feature map storage.

## Key Features
- **Multi-Scenario Support:** Handles both direct 16-row tile write-backs and fragmented single-row pooled write-backs.
- **2D/3D Stride Logic:** Uses a programmable `lstride` to support various feature map formats in system memory.
- **Pipeline Management:** Orchestrates the flow control between registered SRAM reads and external DMA handshaking.
- **Persistent Tracking:** Maintains global row offsets across multiple burst requests within a single task.

## Files
- `csu_wb_agu_to_ext.sv`: Main RTL implementation.

- - -
# CSU Central Register File

## Overview
The `csu_regfile` module is the primary control interface for the Systolic Array accelerator. It implements a memory-mapped register set that handles task configuration, interrupt management, and real-time status monitoring.

## Key Features
- **Shadow-Bank Architecture:** Decouples CPU configuration from hardware execution.
- **Telemetry Aliasing:** Provides high-visibility into hardware internal counters via standard reads.
- **W1C Interrupts:** Robust handling of completion signals.
- **Atomic Dispatch:** Synchronized parameter updates to the active execution plane.

## Integration
This module should be mapped to the system's peripheral bus. It consumes hardware status signals from the CSU Top FSM and provides a consistent configuration struct (`csu_cfg_t`) to all internal Address Generation Units (AGUs).

- - -
# CSU Central Finite State Machine (FSM)

## Overview
The `csu_main_fsm` is the primary orchestrator of the Systolic Array accelerator. It coordinates the lifecycle of a compute tile, managing the transition between data loading, systolic execution, and result draining. It acts as the "brain" of the Control & Status Unit (CSU), ensuring that the Memory Subsystem and Compute Core operate in perfect synchronization.

## Key Responsibilities
- **Lifecycle Management:** Controls the sequence: `IDLE` -> `RELOAD` -> `WAIT_DATA` -> `PRELOAD` -> `COMPUTE` -> `DRAIN` -> `WRITE-BACK`.
- **Mode Switching:** Supports hardware-level reconfiguration for **Convolution (CONV)** and **Fully-Connected (FC)** operations.
- **3D Convolution Support:** Implements Input Channel (IC) barrier logic to manage weight/feature updates across channel volumes.
- **Wavefront Synchronization:** Manages the specific temporal offsets required for systolic data injection and extraction.

## Usage
This module is the top-level controller within the CSU. It receives high-level task triggers from the Register File and provides fine-grained "pop" and "enable" pulses to the L1 buffers and PE array.

- - -
# CSU Top-Level Integration

## Overview
The `csu_top.sv` is the "Command and Control" center of the accelerator. It integrates the register file, address generation units, pooling unit, and the master state machine. It is responsible for translating software-level tasks (defined in CSRs) into hardware-level execution sequences.

## Sub-Module Hierarchy
1. **Control:** `csu_regfile`, `csu_main_fsm`.
2. **Ingress (Fetch):** `csu_agu_ifmap`, `csu_agu_weight`, `csu_agu_bias`.
3. **Egress (Write-back):** `csu_wb_agu_to_buf`, `csu_pooling_unit`, `csu_wb_agu_to_ext`.

## Functional Scope
- **Task Orchestration:** Manages the lifecycle of tiles and layers.
- **Telemetry:** Aliases hardware counters into the CPU register space.
- **Data Normalization:** Reassembles systolic outputs into spatial feature maps.
- **Downsampling:** Performs optional Max/Avg pooling during the write-back phase.
