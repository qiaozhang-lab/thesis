# Hardware/Include/Specification

- - -
# Table of Contents
- [Hardware/Include/Specification](#hardwareincludespecification)
- [Table of Contents](#table-of-contents)
- [Hardware Specification: `def_basic.sv`](#hardware-specification-def_basicsv)
  - [1. Global Parameters](#1-global-parameters)
    - [1.1 Data Widths](#11-data-widths)
    - [1.2 Kernel Constraints](#12-kernel-constraints)
    - [1.3 Array Dimensions](#13-array-dimensions)
  - [2. Compilation Strategy](#2-compilation-strategy)
- [Hardware Specification: `def_compute.sv`](#hardware-specification-def_computesv)
  - [1. Matrix Dimensions](#1-matrix-dimensions)
  - [2. Arithmetic Types](#2-arithmetic-types)
    - [2.1 BoothCodeType\_t (Radix-4)](#21-boothcodetype_t-radix-4)
  - [3. Dependencies](#3-dependencies)
- [Hardware Specification: `def_memory.sv`](#hardware-specification-def_memorysv)
  - [1. Parameter Definitions](#1-parameter-definitions)
    - [1.1 Global Bank Configurations](#11-global-bank-configurations)
    - [1.2 L1 SRAM (Scratchpad)](#12-l1-sram-scratchpad)
    - [1.3 L2 SRAM (Global Buffer)](#13-l2-sram-global-buffer)
  - [2. Dependencies](#2-dependencies)
- [Hardware Specification: `def_csu.sv`](#hardware-specification-def_csusv)
  - [1. `csu_cfg_t` Struct Breakdown](#1-csu_cfg_t-struct-breakdown)
    - [1.1 Global Control (`gctrl`) - 8 bits](#11-global-control-gctrl---8-bits)
    - [1.2 Iteration Parameters](#12-iteration-parameters)
    - [1.3 Memory \& Masking](#13-memory--masking)
    - [1.4 DMA Write-Back](#14-dma-write-back)

- - -
# Hardware Specification: `def_basic.sv`

## 1. Global Parameters

### 1.1 Data Widths
| Parameter | Value | Description |
| :--- | :--- | :--- |
| `WORD_W` | 32 | Full system word width |
| `HALFWORD_W` | 16 | Intermediate precision / PE lane width |
| `BYTE_W` | 8 | Smallest addressable data unit |

### 1.2 Kernel Constraints
| Parameter | Value | Calculation | Description |
| :--- | :--- | :--- | :--- |
| `KERNEL_WIDTH` | 3 | Constant | Bits required for kernel size registers |
| `MAX_KERNEL_W` | 8 | `1 << 3` | Maximum filter width |
| `MAX_KERNEL_H` | 8 | `1 << 3` | Maximum filter height |

### 1.3 Array Dimensions
| Parameter | Value | Calculation |
| :--- | :--- | :--- |
| `SYSTOLIC_ARRAY_W` | 16 | Linked to `HALFWORD_W` |
| `SYSTOLIC_ARRAY_H` | 16 | Linked to `HALFWORD_W` |

## 2. Compilation Strategy
- **Namespace:** `def_basic` (Package)
- **Timeunit:** 1ns / 1ps
- **Guard:** `DEF_BASIC` macro guard included to prevent re-definition errors during multi-file compilation.

- - -
# Hardware Specification: `def_compute.sv`

## 1. Matrix Dimensions
These parameters define the logical bounds of the matrix operations.

| Parameter | Value | Source | Description |
| :--- | :--- | :--- | :--- |
| `MATRIX_H` | 16 | `SYSTOLIC_ARRAY_H` | Logical height of the operation matrix. |
| `MATRIX_W` | 16 | `SYSTOLIC_ARRAY_W` | Logical width of the operation matrix. |

## 2. Arithmetic Types
### 2.1 BoothCodeType_t (Radix-4)
Used for the generation of control signals for the partial product generator (PPG).

| Enum Name | Encoding | Operation |
| :--- | :--- | :--- |
| `Times2` | `3'b000` | Multiplicand << 1 |
| `Times1` | `3'b001` | Multiplicand * 1 |
| `Times0` | `3'b010` | Multiplicand * 0 |
| `TimesNeg1` | `3'b011` | -(Multiplicand * 1) |
| `TimesNeg2` | `3'b100` | -(Multiplicand << 1) |

## 3. Dependencies
- `def_basic.sv`: Required for base array dimensions.

- - -
# Hardware Specification: `def_memory.sv`

## 1. Parameter Definitions

### 1.1 Global Bank Configurations
| Parameter | Description | Logic Source |
| :--- | :--- | :--- |
| `BANK_NUM_W` | Number of horizontal memory banks | `SYSTOLIC_ARRAY_W` |
| `BANK_NUM_H` | Number of vertical memory banks | `SYSTOLIC_ARRAY_H` |
| `BANK_WIDTH_W` | Address bits to select a horizontal bank | `$clog2(BANK_NUM_W)` |

### 1.2 L1 SRAM (Scratchpad)
| Resource | Depth | Width | Address Width |
| :--- | :--- | :--- | :--- |
| **IFMap L1** | `MAX_KERNEL_H` | `W + K_W - 1` | `$clog2(L1_IFMAP_DEPTH)` |
| **Weight L1** | 64 | `BANK_NUM_H` | 6 bits |
| **Bias L1** | `BANK_NUM_H` | `BANK_NUM_W` | `$clog2(L1_BIAS_DEPTH)` |

### 1.3 L2 SRAM (Global Buffer)
| Resource | Bank Count | Depth per Bank | Internal AW |
| :--- | :--- | :--- | :--- |
| **IFMap L2** | `W + K_W - 1` | 1024 | 10 bits |
| **OFMap L2** | `W` | 16 | 4 bits |
| **Weight L2** | `H` | 1024 | 10 bits |
| **Bias L2** | `W` | 16 | 4 bits |

## 2. Dependencies
- `def_basic.sv`: Must be compiled prior to this package to provide array dimensions and kernel size constants.

- - -
# Hardware Specification: `def_csu.sv`

## 1. `csu_cfg_t` Struct Breakdown

### 1.1 Global Control (`gctrl`) - 8 bits
| Bit | Name | Description |
| :--- | :--- | :--- |
| 0 | `START` | Trigger the accelerator execution. |
| 1 | `MODE` | 0: Convolution, 1: Fully-Connected. |
| 2 | `SKEW` | Enable systolic timing skewing for data alignment. |
| 5-6 | `POOL_TYPE`| 00: Max Pooling, 01: Average Pooling. |
| 7 | `WB_EXT_EN`| Enable DMA write-back to external memory. |

### 1.2 Iteration Parameters
| Parameter | Width | Description |
| :--- | :--- | :--- |
| `compute_num`| 16-bit | Iterations per tile. |
| `tile_num` | 16-bit | Total tiles in the current layer. |
| `ic_num` | 16-bit | Total input channels. |

### 1.3 Memory & Masking
- **`row_mask` / `col_mask`:** Used to disable specific PEs or banks when the workload is smaller than the 16x16 hardware grid.
- **`ifmap_sel` / `ofmap_sel`:** 2-bit cluster selection for memory bank management.
- **Base Addresses:** 32-bit pointers (`ifmap_base`, `wgt_base`, `bias_base`) for L2 buffer indexing.

### 1.4 DMA Write-Back
- **`wb_ext_saddr`:** Destination pointer in System DRAM.
- **`istride` / `lstride`:** Defines the 2D/3D memory layout in external storage to handle feature map padding and tiling.
