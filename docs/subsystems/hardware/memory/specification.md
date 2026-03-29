# Hardware/Memory/Specification

----
# Table of contents
- [Hardware/Memory/Specification](#hardwarememoryspecification)
- [Table of contents](#table-of-contents)
- [L1 Memory IFMAP Buffer Specification](#l1-memory-ifmap-buffer-specification)
  - [1. Parameters](#1-parameters)
  - [2. Operating Modes](#2-operating-modes)
  - [3. Physical Constraints](#3-physical-constraints)
- [L1 Memory Bias Buffer Specification](#l1-memory-bias-buffer-specification)
  - [1. Parameters](#1-parameters-1)
  - [2. Operational Behaviors](#2-operational-behaviors)
  - [3. Physical Constraints](#3-physical-constraints-1)
- [L1 Memory Weight Buffer Specification](#l1-memory-weight-buffer-specification)
  - [1. Parameters](#1-parameters-2)
  - [2. Operating Modes](#2-operating-modes-1)
  - [3. Physical Constraints](#3-physical-constraints-2)

---
# L1 Memory IFMAP Buffer Specification

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `BANK_NUM_W` | 16 | Number of active computing columns in the Systolic Array. |
| `MAX_KERNEL_W` | 8 | Maximum supported Convolution Filter width ($K_w$). |
| `MAX_KERNEL_H` | 8 | Maximum supported Convolution Filter height ($K_h$). |
| `L1_IFMAP_WIDTH` | 23 | Total vector width fetched from L2 (`BANK_NUM_W` + `MAX_KERNEL_W` - 1). |
| `L1_IFMAP_DEPTH` | 16 | Depth of the internal FIFO. **Must be a power of 2**. |
| `INT_W` | 8 | Bit-width of a single input feature map element (e.g., INT8). |

## 2. Operating Modes
* **CONV Mode (`fc_mode_i = 0`)**: Automatically shifts vectors horizontally and tracks $K_w \times K_h$ windows. Backtracks read pointers for vertical sliding.
* **FC Mode (`fc_mode_i = 1`)**: Disables shifting and skewing. Routes scalar data directly to Column 0. Columns 1 to N are power-gated (clamped to 0).

## 3. Physical Constraints
* **Clock Domain**: Single synchronous clock domain (`clk_i`).
* **Reset**: Asynchronous active-low reset (`rst_async_n_i`), supplemented by a synchronous task flush (`reload_i`).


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
# L1 Memory Weight Buffer Specification

## 1. Parameters
*(Note: Parameters are inherited from `def_memory.sv`)*

| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `BANK_NUM_H` / `L1_WEIGHT_WIDTH`| 16 | Number of active computing rows/channels in the Systolic Array. |
| `INT_W` | 8 | Bit-width of a single weight value (e.g., INT8). |
| `L1_WEIGHT_DEPTH` | 16 | Depth of the internal vector FIFO. |
| `FIFO_UPPER_LINE` | `DEPTH - 2` | Threshold limit to assert the `almost_full` signal. |

## 2. Operating Modes
* **CONV Mode (`skew_en_i = 1`, `fc_mode_i = 0`)**: FWFT data is pipelined into a `head` stage (matching IFMap latency) and then passed through an escalating delay line (Row $i$ delayed by $i$ cycles).
* **FC Mode (`fc_mode_i = 1`)**: Skew engine is completely bypassed. Data flows combinationally from the FWFT output directly to the compute array.

## 3. Physical Constraints
* **Clock Domain**: Single synchronous clock domain (`clk_i`).
* **Reset**: Asynchronous active-low reset (`rst_async_n_i`), supplemented by a synchronous pointer flush (`reload_i`).

---
