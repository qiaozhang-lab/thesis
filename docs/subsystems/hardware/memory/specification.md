# Hardware/Memory/Specification

----
# Table of contents
- [Hardware/Memory/Specification](#hardwarememoryspecification)
- [Table of contents](#table-of-contents)
- [Hardware Specification: `l1memory_ifmap_buffer.sv`](#hardware-specification-l1memory_ifmap_buffersv)
  - [1. Parameters](#1-parameters)
  - [2. Functional Characteristics](#2-functional-characteristics)
- [L1 Memory Bias Buffer Specification](#l1-memory-bias-buffer-specification)
  - [1. Parameters](#1-parameters-1)
  - [2. Operational Behaviors](#2-operational-behaviors)
  - [3. Physical Constraints](#3-physical-constraints)
- [Hardware Specification: `l1memory_weight_buffer.sv`](#hardware-specification-l1memory_weight_buffersv)
  - [1. Configuration Parameters](#1-configuration-parameters)
  - [2. Performance Metrics](#2-performance-metrics)
  - [3. Power Management](#3-power-management)
- [Hardware Specification: `l2memory_bias_buffer.sv`](#hardware-specification-l2memory_bias_buffersv)
  - [1. Memory Configuration](#1-memory-configuration)
  - [2. Port Specifications](#2-port-specifications)
  - [3. Timing](#3-timing)
- [Hardware Specification: `l2memory_ifmap_buffer.sv`](#hardware-specification-l2memory_ifmap_buffersv)
  - [1. Capacity \& Dimensions](#1-capacity--dimensions)
  - [2. Operational Limits](#2-operational-limits)
  - [3. Timing Characteristics](#3-timing-characteristics)
- [Hardware Specification: `l2memory_ofmap_buffer.sv`](#hardware-specification-l2memory_ofmap_buffersv)
  - [1. Parameters \& Capacity](#1-parameters--capacity)
  - [2. Timing Specifications](#2-timing-specifications)
  - [3. Logic Characteristics](#3-logic-characteristics)
- [Hardware Specification: `l2memory_weight_buffer.sv`](#hardware-specification-l2memory_weight_buffersv)
  - [1. Physical Parameters](#1-physical-parameters)
  - [2. Performance](#2-performance)
  - [3. Logic Requirements](#3-logic-requirements)
- [Hardware Specification: `memory_top.sv`](#hardware-specification-memory_topsv)
  - [1. Subsystem Capacities](#1-subsystem-capacities)
  - [2. Timing and Throughput](#2-timing-and-throughput)
  - [3. Physical Requirements](#3-physical-requirements)

---
# Hardware Specification: `l1memory_ifmap_buffer.sv`

## 1. Parameters
| Parameter | Value | Description |
| :--- | :--- | :--- |
| `SR_CHAIN_WIDTH` | `BANK_NUM_W` | Number of output lanes (matches Array Width). |
| `L1_IFMAP_DEPTH` | `MAX_KERNEL_H` | Rows stored for vertical window reuse. |
| `L1_IFMAP_WIDTH` | `W + K_W - 1` | Width of the internal SRAM line (includes padding). |

## 2. Functional Characteristics
- **Bypass Logic:** Combinational paths allow data to exit the module on the same cycle it is read from the internal memory (`fwft_data`).
- **Isolation:** Unmasked columns are driven to `0` and their `valid` signals are suppressed to ensure downstream PEs remain idle, significantly reducing switching power.
- **Backtracking:** Supports `is_multi_input_channels_i` logic to handle 3D convolution volume traversal.


---
# L1 Memory Bias Buffer Specification

## 1. Parameters
*(Note: Parameters are inherited from `def_memory.sv`)*

| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `BANK_NUM_H` / `L1_BIAS_WIDTH`| 16 | Number of active computing rows/channels in the Systolic Array. |
| `ACC_W` | 32 | Bit-width of a single bias value (usually matches Accumulator width, e.g., INT32). |
| `L1_BIAS_DEPTH` | 16 | Depth of the internal vector FIFO. **Must be a power of 2**. |
| `L1_BIAS_AW` | 4 | Address width for the FIFO pointers ($\log_2(16)$). |

## 2. Operational Behaviors
* **Write Masking (`l2_bias_we_i`)**: If a bit is `0`, the corresponding hardware channel ignores incoming L2 data and securely writes `0` into the SRAM instead.
* **Read Masking (`preload_mask_i`)**: If a bit is `0`, or if the FIFO is empty, the output (`l1_bias_data_o`) is clamped to `0`.

## 3. Physical Constraints
* **Clock Domain**: Single synchronous clock domain (`clk_i`).
* **Reset**: Asynchronous active-low reset (`rst_async_n_i`).

---
# Hardware Specification: `l1memory_weight_buffer.sv`

## 1. Configuration Parameters
| Parameter | Description | Typical Value |
| :--- | :--- | :--- |
| `L1_WEIGHT_DEPTH` | Depth of the FIFO (Number of vectors). | 64 |
| `L1_WEIGHT_WIDTH` | Number of banks (Matches Array Height). | 16 |
| `BYTE_W` | Individual data element width. | 8 bits |

## 2. Performance Metrics
- **Throughput:** 1 wide vector (128 bits @ 16 banks) per cycle.
- **Access Latency:**
    - CONV Mode: 0 cycles (Row 0) to 15 cycles (Row 15).
    - FC Mode: 0 cycles (All Rows).
- **FIFO Thresholds:** `almost_full` triggers when the buffer has 2 or fewer empty slots remaining.

## 3. Power Management
- **Operand Isolation:** Mask-controlled zeroing of output data.
- **Gated Skew:** `skew_en_i` prevents shift register toggling when the compute array is stalled.

---
# Hardware Specification: `l2memory_bias_buffer.sv`

## 1. Memory Configuration
| Parameter | Value | Calculation |
| :--- | :--- | :--- |
| **Total Banks** | 16 | `L2_BIAS_BANK` |
| **Depth per Bank**| 16 | `L2_BIAS_DEPTH` |
| **Total Capacity**| 1024 Bytes | 16 banks * 16 rows * 4 bytes |
| **Data Width** | 32 bits | `WORD_W` |

## 2. Port Specifications
- **DMA Write Port:** Single 32-bit channel with bank-addressing.
- **AGU Read Port:** 16x 32-bit parallel channels (Asynchronous/Combinational).

## 3. Timing
- **Write Latency:** 1 Clock Cycle (Registered write).
- **Read Latency:** 0 Clock Cycles (Combinational read-out from `rd_addr_i`).

- - -
# Hardware Specification: `l2memory_ifmap_buffer.sv`

## 1. Capacity & Dimensions
| Parameter | Value | Description |
| :--- | :--- | :--- |
| **Bank Count** | 23 | Total parallel banks (`W + MAX_K_W - 1`). |
| **Depth per Bank**| 1024 | Total rows per bank. |
| **Total Precision**| 8-bit | `BYTE_W` per pixel. |
| **Total Size** | 46 KB | (23 banks * 1024 rows * 1 byte) * 2 clusters. |

## 2. Operational Limits
- **Max Frequency:** 1.2 GHz (Targeted).
- **Read Throughput:** 184 bits/cycle (23 banks * 8 bits).
- **Write Throughput:** 184 bits/cycle.

## 3. Timing Characteristics
- **Read Latency:** 1 cycle from `rd_en` to `valid_o`.
- **Write Latency:** 1 cycle (SRAM standard).
- **Control Latency:** Selector changes take effect on the next clock edge.

- - -
# Hardware Specification: `l2memory_ofmap_buffer.sv`

## 1. Parameters & Capacity
| Parameter | Value | Description |
| :--- | :--- | :--- |
| **Banks** | 16 | Matches `SYSTOLIC_ARRAY_W`. |
| **Depth** | 16 | Matches `SYSTOLIC_ARRAY_H`. |
| **Data Width** | 8-bit | `BYTE_W`. |
| **Total Size** | 512 Bytes | (16 banks * 16 rows * 1 byte) * 2 tiles. |

## 2. Timing Specifications
- **Write Port:** 1-cycle registered write.
- **Read Port:** 1-cycle registered read (Synchronous SRAM style).
- **Max Frequency:** 1.2 GHz (Target).

## 3. Logic Characteristics
- **Reset:** `rst_async_n_i` only clears the output registers, not the SRAM contents.
- **Selection:** `ofmap_pp_sel_i` provides immediate structural switching.

- - -
# Hardware Specification: `l2memory_weight_buffer.sv`

## 1. Physical Parameters
| Parameter | Value | Description |
| :--- | :--- | :--- |
| **Banks** | 16 | `L2_WEIGHT_BANK` (matches Array Height). |
| **Depth** | 1024 | `L2_WEIGHT_DEPTH` words per bank. |
| **Width** | 8-bit | `BYTE_W` per weight. |
| **Total Capacity** | 32 KB | (16 banks * 1024 rows * 1 byte) * 2 clusters. |

## 2. Performance
- **Read Latency:** 1 cycle.
- **Throughput:** 128 bits/cycle (16 bytes).
- **Control Response:** `pingpong_sel_i` takes effect on the next clock edge.

## 3. Logic Requirements
- **Write Port:** Fully registered, supports 16-way parallel writes.
- **Read Port:** Fully registered with integrated masking logic.

- - -
# Hardware Specification: `memory_top.sv`

## 1. Subsystem Capacities
| Buffer | Cluster Count | Capacity per Cluster | Precision |
| :--- | :--- | :--- | :--- |
| **IFMap L2** | 2 (Ping/Pong) | 23 Banks x 1024 Rows | 8-bit |
| **Weight L2**| 2 (Ping/Pong) | 16 Banks x 1024 Rows | 8-bit |
| **Bias L2**  | 2 (Ping/Pong) | 16 Banks x 16 Rows | 32-bit |
| **OFMap L2** | 2 (Ping/Pong) | 16 Banks x 16 Rows | 8-bit |

## 2. Timing and Throughput
- **Base Latency:** 2 cycles (L2 Read + L1 Setup).
- **Max Skew Latency:** 15 cycles (for Row/Col 15).
- **Peak Throughput:**
    - 16 Weights/cycle (128-bit).
    - 16 IFMaps/cycle (128-bit).
    - 16 Biases/cycle (512-bit).

## 3. Physical Requirements
- **Clock:** Single synchronous domain `clk_i`.
- **Reset:** Asynchronous, active-low `rst_async_n_i`.
