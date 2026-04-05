# Configurable CNN Accelerator for Edge Computation: 16x16 Heterogeneous Systolic Array Accelerator

[![Hardware](https://img.shields.io/badge/Hardware-SystemVerilog-blue.svg)](#)
[![Precision](https://img.shields.io/badge/Precision-INT8%20%2F%20INT32-orange.svg)](#)
[![Architecture](https://img.shields.io/badge/Architecture-DAE%20%7C%20Systolic-red.svg)](#)
[![Status](https://img.shields.io/badge/Status-Fully%20Verified-success.svg)](#)
[![Author](https://img.shields.io/badge/Author-Qiao%20Zhang-purple.svg)](#)

## Tables of Contents
- [Configurable CNN Accelerator for Edge Computation: 16x16 Heterogeneous Systolic Array Accelerator](#configurable-cnn-accelerator-for-edge-computation-16x16-heterogeneous-systolic-array-accelerator)
  - [Tables of Contents](#tables-of-contents)
  - [Overview](#overview)
  - [✨ Key Architectural Features](#-key-architectural-features)
    - [🧠 Heterogeneous Compute Core](#-heterogeneous-compute-core)
    - [💾 Two-Tier Memory Hierarchy \& Dataflow](#-two-tier-memory-hierarchy--dataflow)
    - [🕹️ Control and Status Unit (CSU) \& DMA](#️-control-and-status-unit-csu--dma)
  - [📂 Repository Structure](#-repository-structure)
  - [💻 Hardware Simulation \& Software Model](#-hardware-simulation--software-model)
  - [🔍 End-to-End Verification Flow](#-end-to-end-verification-flow)
  - [🛠️ CSU Register Map (MMIO)](#️-csu-register-map-mmio)
  - [📜 Author \& License](#-author--license)

---

## Overview
The **Seamless NPU Core** is a high-performance, energy-efficient Deep Learning Accelerator built around a **16x16 Heterogeneous Systolic Array**. Designed from scratch in SystemVerilog, it utilizes a **Decoupled Access-Execute (DAE)** architecture that seamlessly overlaps memory data transfers with array computation, ensuring maximum MAC utilization.

The accelerator is fully verified with a complete **LeNet-5** inference pipeline (`CONV1 -> Pool1 -> CONV2 -> Pool2 -> FC1 -> FC2 -> FC3`). It natively supports both 2D/3D Convolutional layers and Fully-Connected (FC) layers, featuring hardware-level optimizations like dynamic spatial pooling, pipeline backpressure management, and intelligent power-gating, making it an ideal IP for edge AI applications.

---

## ✨ Key Architectural Features

### 🧠 Heterogeneous Compute Core
- **Dual-Mode Processing Elements (PEs):**
  - **CONV Mode:** Standard 2D systolic dataflow for high-throughput spatial convolutions.
  - **FC Mode (Hybrid Column 0):** Specialized data-broadcasting to Column 0 for efficient Vector-Matrix Multiplications.
- **Operand Isolation & Power Gating:** Integrated masking automatically isolates toggling on unused columns (Columns 1-15 during FC mode or padded boundary computations), saving significant dynamic power.
- **Post-Processing Unit (PPU):** In-pipeline Hardware ReLU activation, 32-bit to 8-bit quantization (Shift/Saturate), and sequential bias injection.

### 💾 Two-Tier Memory Hierarchy & Dataflow
- **L2 Global Buffers (Centralized SRAM):** Highly banked (23-Bank IFMap, 16-Bank Weight/Bias/OFMap) with **Ping-Pong Double Buffering**. Allows background AGUs to fetch "Tile N+1" via DMA while the systolic array computes "Tile N".
- **L1 Local Buffers (Wavefront Generators):**
  - **0-Bubble FWFT FIFOs:** Bridges L2 SRAM read latency and feeds the systolic array seamlessly.
  - **Diagonal Skew Engine:** Automatically formats flat memory vectors into the spatial-temporal "staircase" required by the 2D systolic grid.
  - **Sliding Window 2D FSM:** Handles feature map shifting and exact pointer backtracking for overlapped sliding windows without redundant L2 fetches.

### 🕹️ Control and Status Unit (CSU) & DMA
- **Shadow-Banked Register File:** CPU writes to a "Pending" bank; hardware atomically swaps to the "Active" bank upon task completion, preventing configuration collision.
- **Barrier-Aware AGUs (Address Generation Units):** Intelligent DMA engines feature hardware barriers for 3D Convolution (Multi-IC) synchronization and respond dynamically to L1 FIFO backpressure.
- **Multi-Burst DMA Write-Back & Dynamic Pooling:** A completely customized write-back pipeline with a **2x2 Dynamic Spatial Pooling Unit** (Max/Average). It tracks global output boundaries and precisely generates row-by-row external DMA bursts, effectively eliminating redundant memory traffic and "phantom exports".

---

## 📂 Repository Structure

```text
thesis_main/
├── hardware/
│   ├── rtl/
│   │   ├── compute/       # 16x16 Systolic array, PEs, PPU, Deskew FIFO
│   │   ├── csu/           # Control FSM, AGUs (IFMap/Weight/Bias), DMA WB, RegFile
│   │   ├── memory/        # L1 (Skew Engines) and L2 (Ping-Pong SRAM) hierarchies
│   │   ├── interface/     # Bus protocol definitions
│   │   ├── include/       # Global SV parameter packages (def_basic, def_csu, etc.)
│   │   ├── core/          # Top-level integration (core_top.sv)
│   │   └── init_files/    # Auto-generated Hex files for simulation stimulus
│   ├── sim/
│   │   ├── tb_core_top.sv # Interrupt-driven, end-to-end multi-layer testbench
│   │   ├── unit_tests/    # Granular testbenches for FIFOs, PEs, and Adders
│   │   └── Makefile       # Compilation & Simulation recipes (VCS/Verdi)
│   └── syn/               # Logic synthesis scripts
├── model/
│   ├── src/
│   │   ├── LeNet/         # PyTorch Model Definition (LeNet5.py, weights.pth)
│   │   └── scripts/       # Golden model exporters (export_conv1.py, export_fc.py, etc.)
├── verif/
│   ├── scripts/           # Python verification scripts to compare RTL vs Golden outputs
│   └── golden_model_debug/# Step-by-step PPU dumps (MAC -> Bias -> ReLU -> Quant)
└── docs/                  # Architecture diagrams, interface specs, and dev guides
```

---

## 💻 Hardware Simulation & Software Model

This project relies on absolute **Bit-Accurate Matching** between the SystemVerilog RTL and a quantized PyTorch model.

The software model (`model/src/scripts/`) handles:
1. **Quantization:** Converts floating-point weights and activations to INT8, and biases to INT32 based on defined hardware scale factors.
2. **Data Formatting:** Packs weights into 128-bit/48-bit wide Memory Banks, flattens tensors (C, H, W) for FC mode, and adds necessary spatial paddings.
3. **Golden Emulation:** Accurately mimics the hardware's Post-Processing Unit (PPU) order: `MAC Accumulation -> Add Bias -> ReLU -> Right Shift -> Saturate Int8`.

---

## 🔍 End-to-End Verification Flow

Follow these steps to run a full `CONV1 -> CONV2 -> FC1 -> FC2 -> FC3` verification cycle:

**Step 1: Generate Golden Data & Stimulus Hex Files**
```bash
cd model/src/scripts/
# Export layer-by-layer stimulus and golden verification data
python3 export_conv1.py
python3 export_conv2.py
python3 export_fc.py
```
*(This populates `hardware/rtl/init_files/` with accurately formatted `.hex` files).*

**Step 2: Run RTL Simulation**
```bash
cd ../../../hardware/sim/
# Compile and run the complete interrupt-driven Testbench
make all
# To inspect waveforms:
make dbg  # Opens Verdi / GTKWave
```
*(The Testbench will generate `tb_convX_ofmap.hex` and `tb_fcX_ofmap.hex` locally containing the true RTL output).*

**Step 3: Compare Results**
```bash
cd ../../verif/scripts/
# Compare RTL generated hex files against Python golden outputs
python3 debug_conv1.py
python3 debug_fc1.py
```
*If everything is correct, the verification scripts will report 0 mismatch errors.*

---

## 🛠️ CSU Register Map (MMIO)

Software interacts with the hardware through the CSU. Configuration is staged in a **Pending Bank** and atomically swapped to the **Active Bank** upon request.

| Offset | Name | Bits | Access | Description |
| :--- | :--- | :--- | :--- | :--- |
| **0x00** | **GLOBAL_CTRL** | [7:0] | R/W | **GCTRL:** [0] START, [1] Mode (CONV/FC), [3] IC_Loop, [4] Pool_En |
| | | [8] | W | **Bank Swap Request:** Write 1 to trigger Pending -> Active swap |
| **0x04** | **GLOBAL_STATUS**| [0] | R | **Busy Flag:** 1 if hardware is currently executing a task |
| | | [1] | R/W1C | **Tile Done IRQ:** Set on tile completion; Write 1 to clear |
| | | [2] | R/W1C | **Layer Done IRQ:** Set on layer completion; Write 1 to clear |
| **0x08** | **TILE_CFG** | [15:0] | R/W | **Total Tile Number:** Total tiles to process in current layer |
| | | [31:16]| R | **Compute Progress:** Number of rows processed in current tile |
| **0x0C** | **IC_CFG** | [15:0] | R/W | **Total IC Number:** Total input channels |
| | | [31:16]| R | **IC Progress:** IC fetch count for current tile |
| **0x10** | **MASK_CFG** | [15:0] | R/W | **Row Mask:** 16-bit weight row enable mask |
| | | [31:16]| R/W | **Col Mask [15:0]:** Lower 16 bits of IFMap/OFMap column mask |
| **0x14** | **BANK_CFG** | [6:0] | R/W | **Selectors:** {Bias_Sel, DMA_Sel, OFMap_Sel, IFMap_Sel} |
| | | [30:24]| R/W | **Col Mask [22:16]:** Upper 7 bits of column mask (total 23 bits) |
| **0x20** | **IFMAP_BASE** | [31:0] | R/W | **L2 IFMap Base Address:** Start address in L2 SRAM |
| **0x24** | **WGT_BASE** | [31:0] | R/W | **L2 Weight Base Address:** Start address in L2 SRAM |
| **0x28** | **BIAS_BASE** | [31:0] | R/W | **L2 Bias Base Address:** Start address in L2 SRAM |
| **0x30** | **GEOM_CFG** | [31:0] | R/W | **Geometry:** {Tile_H[7:0], Tile_W[7:0], K_H[7:0], K_W[7:0]} |
| **0x34** | **FC_LEN** | [31:0] | R/W | **FC Mode Cycles:** Total cycles for Fully-Connected layer |
| **0x3C** | **FETCH_LEN** | [31:0] | R/W | **Weight Fetch Len:** Per-channel weight fetch length |
| **0x48** | **WB_SADDR** | [31:0] | R/W | **External Destination:** DRAM address for write-back |
| **0x50** | **ACT_BND** | [31:0] | R/W | **Active Boundary:** {Activate_Col[15:0], Activate_Row[15:0]} |
| **0x54** | **WB_LSTRIDE** | [31:0] | R/W | **Line Stride:** DRAM address stride between output lines |

> **⚠️ Critical Usage Flow:**
> 1. Write parameter configurations to `0x08` ~ `0x54` (These write to the *Pending Bank* safely).
> 2. Write mode flags to `0x00`, ensuring `Bit[8]` is set to `1`.
> 3. The CSU will atomically copy the Pending Bank to the Active Bank and assert the `START` signal to awaken the hardware.

---

## 📜 Author & License
- **Author:** Qiao Zhang
- **Date:** April 2026
- **Institution/Context:** Master's Thesis Project - Hardware Acceleration of Deep Learning
- **Status:** Fully Verified (Data Path & Control Path closed-loop)

