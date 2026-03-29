# Hardware/Memory/Interface

---
# Table of Contents
- [Hardware/Memory/Interface](#hardwarememoryinterface)
- [Table of Contents](#table-of-contents)
- [L1 Memory IFMAP Buffer Port Interface Details](#l1-memory-ifmap-buffer-port-interface-details)
  - [Control \& Status Unit (CSU)](#control--status-unit-csu)
  - [L2 Producer Interface (Write)](#l2-producer-interface-write)
  - [Compute Consumer Interface (Read)](#compute-consumer-interface-read)
- [L1 Memory Bias Buffer Port Interface Details](#l1-memory-bias-buffer-port-interface-details)
  - [1. L2 Write Interface (Producer)](#1-l2-write-interface-producer)
  - [2. Compute Top Interface (Consumer)](#2-compute-top-interface-consumer)
- [L1 Memory Weight Buffer Port Interface Details](#l1-memory-weight-buffer-port-interface-details)
  - [1. Control \& Status Unit (CSU)](#1-control--status-unit-csu)
  - [2. L2 Producer Interface (Write)](#2-l2-producer-interface-write)
  - [3. Compute Array Interface (Consumer)](#3-compute-array-interface-consumer)

---
# L1 Memory IFMAP Buffer Port Interface Details

## Control & Status Unit (CSU)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `fc_mode_i` | IN | 1 | `1` = Fully Connected Mode, `0` = Convolution Mode. |
| `skew_en_i` | IN | 1 | `1` = Enable diagonal staircase delay for Systolic Array. |
| `kernel_w_i` | IN | $\log_2(MAX)$ | Current filter width (e.g., 3 for 3x3). |
| `kernel_h_i` | IN | $\log_2(MAX)$ | Current filter height (e.g., 3 for 3x3). |
| `l1_ifmap_mask_i` | IN | `BANK_NUM_W` | Bitmask. `0` clamps the respective column to `0` for power saving. |
| `conv_row_has_fed_o` | OUT| 1 | Flags downstream that 1 row of the window is complete. |
| `conv_win_has_fed_o` | OUT| 1 | Flags downstream that the entire $K \times K$ window is complete. |
| `pop_i` | IN | 1 | Read request from the Compute Array. |
| `reload_i` | IN | 1 | **Crucial:** Synchronous pulse to clear all pointers between tasks. |
| `is_multi_input_channels_i`| IN | 1 | Modifies backtracking behavior for channel depth switching. |

## L2 Producer Interface (Write)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_ifmap_valid_i` | IN | 1 | Valid flag for incoming L2 data. |
| `l2_ifmap_we_i` | IN | `L1_IFMAP_WIDTH`| Write enable mask (byte/word selection). |
| `l2_ifmap_data_i` | IN | `L1_IFMAP_WIDTH`| Wide incoming data payload. |
| `l1_ifmap_full_o` | OUT| 1 | Backpressure: FIFO is full, stop sending. |
| `l1_ifmap_empty_o`| OUT| 1 | Status: FIFO has no data. |

## Compute Consumer Interface (Read)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `ifmap_valid_o` | OUT| `BANK_NUM_W` | Valid flags for each output column. |
| `ifmap_data_o` | OUT| `BANK_NUM_W` | Data payload feeding the MAC arrays. |


---
# L1 Memory Bias Buffer Port Interface Details

## 1. L2 Write Interface (Producer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_bias_valid_i` | IN | 1 | Global write enable / Push trigger from L2 DMA. |
| `l2_bias_we_i` | IN | `WIDTH` | Per-channel write mask (1 = write data, 0 = write 0). |
| `l2_bias_data_i` | IN | `WIDTH * ACC_W` | Dense bias vector incoming from L2. |
| `l1_bias_full_o` | OUT| 1 | Backpressure flag. `1` means FIFO is full. |
| `l1_bias_empty_o` | OUT| 1 | Status flag. `1` means FIFO is empty. |

## 2. Compute Top Interface (Consumer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `preload_pulse_i` | IN | 1 | Pop trigger. Increments the read pointer on the next clock edge. |
| `preload_mask_i` | IN | `WIDTH` | Per-channel output mask (1 = output data, 0 = clamp to 0). |
| `l1_bias_data_o` | OUT| `WIDTH * ACC_W` | Bias vector output routed directly to the array Accumulators. |

---
# L1 Memory Weight Buffer Port Interface Details

## 1. Control & Status Unit (CSU)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `fc_mode_i` | IN | 1 | `1` = Bypass Skew Engine (Fully Connected Mode). |
| `skew_en_i` | IN | 1 | `1` = Enable diagonal staircase delay. |
| `reload_i` | IN | 1 | Soft reset. Flushes FIFO pointers and clears Skew Engine. |
| `pop_i` | IN | 1 | Pop request from the L1 Compute Controller. |
| `l1_weight_mask_i` | IN | `WIDTH` | Output read mask. `0` isolates the row to save power. |

## 2. L2 Producer Interface (Write)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_weight_valid_i` | IN | 1 | Push trigger from L2 AGU. |
| `l2_weight_we_i` | IN | `WIDTH` | Per-channel write mask (1 = write data, 0 = write 0). |
| `l2_weight_data_i` | IN | `WIDTH * INT_W` | Dense weight vector from L2. |
| `l1_weight_almost_full_o` | OUT| 1 | Throttle flag: FIFO has $\le 2$ empty slots left. |
| `l1_weight_empty_o` | OUT| 1 | Status flag: FIFO is completely empty. |

## 3. Compute Array Interface (Consumer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `weight_valid_o` | OUT| `WIDTH` | Per-row valid flags (skewed). |
| `weight_data_o` | OUT| `WIDTH * INT_W` | Weight vectors (skewed) feeding the MAC arrays. |
