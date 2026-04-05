# Hardware/Memory/Interface

---
# Table of Contents
- [Hardware/Memory/Interface](#hardwarememoryinterface)
- [Table of Contents](#table-of-contents)
- [L1 IFMap Buffer Port Interface Details](#l1-ifmap-buffer-port-interface-details)
  - [1. Global \& CSU Control](#1-global--csu-control)
  - [2. Producer Interface (L2 SRAM Side)](#2-producer-interface-l2-sram-side)
  - [3. Consumer Interface (Systolic Array Side)](#3-consumer-interface-systolic-array-side)
- [L1 Memory Bias Buffer Port Interface Details](#l1-memory-bias-buffer-port-interface-details)
  - [1. L2 Write Interface (Producer)](#1-l2-write-interface-producer)
  - [2. Compute Top Interface (Consumer)](#2-compute-top-interface-consumer)
- [L1 Weight Buffer Port Interface Details](#l1-weight-buffer-port-interface-details)
  - [1. Global \& Control Interface](#1-global--control-interface)
  - [2. Stream Interfaces](#2-stream-interfaces)
- [L2 Bias Buffer Port Interface Details](#l2-bias-buffer-port-interface-details)
  - [1. Global \& Control Interface](#1-global--control-interface-1)
  - [2. DMA Write Port (Producer)](#2-dma-write-port-producer)
  - [3. AGU Read Port (Consumer)](#3-agu-read-port-consumer)
- [L2 IFMap Buffer Port Interface Details](#l2-ifmap-buffer-port-interface-details)
  - [1. Global \& Control Interface](#1-global--control-interface-2)
  - [2. AGU Read Interface (Consumer Side)](#2-agu-read-interface-consumer-side)
  - [3. DMA Write Interface (Producer Side)](#3-dma-write-interface-producer-side)
- [L2 OFMap Buffer Port Interface Details](#l2-ofmap-buffer-port-interface-details)
  - [1. Global \& Ping-Pong Control](#1-global--ping-pong-control)
  - [2. Producer Interface (Compute Write-Back)](#2-producer-interface-compute-write-back)
  - [3. Consumer Interface (Pooling / DMA Read)](#3-consumer-interface-pooling--dma-read)
- [L2 Weight Buffer Port Interface Details](#l2-weight-buffer-port-interface-details)
  - [1. Global \& Control Interface](#1-global--control-interface-3)
  - [2. DMA Write Interface (Producer Side)](#2-dma-write-interface-producer-side)
  - [3. AGU Read Interface (Consumer Side)](#3-agu-read-interface-consumer-side)
- [Memory Subsystem Top-Level Interface Details](#memory-subsystem-top-level-interface-details)
  - [1. System DMA Interface (L2 Ingress)](#1-system-dma-interface-l2-ingress)
  - [2. CSU Control Interface (Task Management)](#2-csu-control-interface-task-management)
  - [3. Compute Engine Interface (To Systolic Array)](#3-compute-engine-interface-to-systolic-array)

---
# L1 IFMap Buffer Port Interface Details

## 1. Global & CSU Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `fc_mode_i` | IN | 1 | `1` = FC Mode (direct routing), `0` = CONV Mode (sliding window). |
| `skew_en_i` | IN | 1 | Enables diagonal systolic delay line. |
| `kernel_w/h_i` | IN | `KERNEL_WIDTH`| Current layer kernel dimensions. |
| `l1_ifmap_mask_i`| IN | `BANK_NUM_W` | Bitmask to gate data to specific PE columns (1=active). |
| `pop_i` | IN | 1 | Request from Compute Array for the next data element/window. |
| `reload_i` | IN | 1 | Synchronous reset for internal pointers (used at start of tile). |

## 2. Producer Interface (L2 SRAM Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_ifmap_valid_i`| IN | 1 | Data valid from L2 SRAM. |
| `l2_ifmap_we_i` | IN | `L1_IFMAP_WIDTH`| Byte-enable mask for incoming wide vector. |
| `l2_ifmap_data_i` | IN | `BYTE_W` [N]| Wide vector containing feature map pixels. |
| `l1_ifmap_empty_o`| OUT | 1 | Buffer is empty; stalling compute array. |

## 3. Consumer Interface (Systolic Array Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `ifmap_valid_o` | OUT | `SR_CHAIN_WIDTH`| Valid strobe for each PE column. |
| `ifmap_data_o` | OUT | `BYTE_W` [N]| Skewed/formatted data vector feeding the Array West edge. |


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
# L1 Weight Buffer Port Interface Details

## 1. Global & Control Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `fc_mode_i` | IN | 1 | `1` = Fully-Connected (Bypass Skew), `0` = CONV (Enable Skew). |
| `skew_en_i` | IN | 1 | Enable signal for the diagonal delay line shift registers. |
| `reload_i` | IN | 1 | Synchronous pointer reset to clear the buffer for a new tile. |
| `pop_i` | IN | 1 | Read request from the Systolic Array control logic. |
| `l1_weight_mask_i` | IN | `L1_WEIGHT_W` | Operand isolation mask. `0` = Force data/valid to zero to save power. |

## 2. Stream Interfaces
| Interface Name | Dir | Payload | Description |
| :--- | :--- | :--- | :--- |
| **L2 Interface** | SLAVE | `BYTE_W` [N] | Wide vector input from L2 Weight SRAM. |
| `l2_weight_valid_i`| IN | 1 | High when valid weight data is presented by L2. |
| `l2_weight_we_i` | IN | `L1_WEIGHT_W` | Per-byte write enable for the incoming vector. |
| **Compute Interface**| MASTER| `BYTE_W` [N] | Skewed weight vector feeding the Systolic Array North edge. |
| `weight_valid_o` | OUT | 1 [N] | Per-row valid signals (staggered in CONV mode). |
| `weight_data_o` | OUT | `BYTE_W` [N] | Weight data bits (staggered in CONV mode). |

- - -
# L2 Bias Buffer Port Interface Details

## 1. Global & Control Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `bias_bank_sel_i` | IN | 1 | **Ping-Pong Selector:** `0` = AGU reads Ping / DMA writes Pong. `1` = AGU reads Pong / DMA writes Ping. |

## 2. DMA Write Port (Producer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_bias_wr_en_i` | IN | 1 | Master write enable for the DMA controller. |
| `l2_bias_wr_bank_i` | IN | `L2_BIAS_BANK_AW`| Index of the specific bank to be updated. |
| `l2_bias_wr_addr_i` | IN | `L2_BIAS_AW` | Row address within the selected bank. |
| `l2_bias_wr_data_i` | IN | `WORD_W` (32) | 32-bit Bias payload from external memory. |

## 3. AGU Read Port (Consumer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_bias_rd_en_i` | IN | 1 | Read strobe from the Address Generation Unit. |
| `agu_bias_rd_addr_i`| IN | `L2_BIAS_AW` | **Shared Address:** All banks are read at this index simultaneously. |
| `l2_bias_data_vec_o`| OUT | `WORD_W` [16]| **Parallel Vector:** 16x32-bit biases provided to the compute engine. |

- - -
# L2 IFMap Buffer Port Interface Details

## 1. Global & Control Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `ifmap_sel_i` | IN | 1 | **Ping-Pong Selector:** `0` = Compute reads RAM A / DMA writes RAM B. `1` = Compute reads RAM B / DMA writes RAM A. |
| `ifmap_col_mask_i` | IN | `L2_IFMAP_BANK` | **Power Mask:** `1` = Enable bank read, `0` = Gate bank to save power. |

## 2. AGU Read Interface (Consumer Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_ifmap_rd_en_i` | IN | 1 | Read strobe from the Address Generation Unit. |
| `agu_ifmap_addr_i` | IN | `L2_IFMAP_AW` | Shared address for the vectorized read operation. |
| `l2_ifmap_valid_o` | OUT | 1 | Indicates valid data on the output bus (1-cycle latency). |
| `l2_ifmap_we_o` | OUT | `L2_IFMAP_BANK` | Latched version of the column mask (used as Write-Enable for L1). |
| `l2_ifmap_data_o` | OUT | `BYTE_W` [23]| Parallel vector of feature map pixels (8-bit each). |

## 3. DMA Write Interface (Producer Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_en_i` | IN | 1 | Master write enable for the DMA data loader. |
| `dma_addr_i` | IN | `L2_IFMAP_AW` | Write address for the incoming DMA vector. |
| `dma_wdata_i` | IN | `BYTE_W` [23]| Full-bandwidth input vector from external DRAM. |

- - -
# L2 OFMap Buffer Port Interface Details

## 1. Global & Ping-Pong Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `ofmap_pp_sel_i` | IN | 1 | **Ping-Pong Selector:** `0` = Write Tile A / Read Tile B. `1` = Write Tile B / Read Tile A. |
| `wb_col_mask_i` | IN | `L2_OFMAP_BANK`| **Write Mask:** `1` = Enable bank write, `0` = Gate bank to save power. |

## 2. Producer Interface (Compute Write-Back)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_wb_wr_en_i` | IN | 1 | Write strobe from the Write-Back Address Generation Unit. |
| `agu_wb_addr_i` | IN | `L2_OFMAP_AW` | Target row address for the incoming systolic vector. |
| `agu_wb_data_i` | IN | `BYTE_W` [16]| 16x8-bit accumulated results from the Compute Engine. |

## 3. Consumer Interface (Pooling / DMA Read)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `pool_dma_rd_en_i` | IN | 1 | Read strobe from the Pooling unit or DMA controller. |
| `pool_dma_rd_addr_i`| IN | `L2_OFMAP_AW` | Target row address to be read for downstream tasks. |
| `pool_dma_rd_data_o`| OUT | `BYTE_W` [16]| **Parallel Vector:** 16x8-bit spatial row (1-cycle latency). |

- - -
# L2 Weight Buffer Port Interface Details

## 1. Global & Control Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `pingpong_sel_i` | IN | 1 | **Ping-Pong Selector:** `1` = DMA -> Ping / AGU -> Pong. `0` = DMA -> Pong / AGU -> Ping. |
| `row_mask_i` | IN | `L2_WEIGHT_BANK`| **Power Mask:** `1` = Enable row read, `0` = Clamped to zero for operand isolation. |

## 2. DMA Write Interface (Producer Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_wgt_valid_i` | IN | 1 | Write strobe from the DMA controller. |
| `dma_wgt_addr_i` | IN | `L2_WEIGHT_AW` | Target address for the weight vector loading. |
| `dma_wgt_data_i` | IN | `BYTE_W` [16]| Parallel 16x8-bit weight vector from external memory. |

## 3. AGU Read Interface (Consumer Side)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_wgt_rd_en_i` | IN | 1 | Read enable strobe from the Address Generation Unit. |
| `agu_wgt_addr_i` | IN | `L2_WEIGHT_AW` | Source address for weight streaming. |
| `l2_weight_valid_o`| OUT | 1 | Valid strobe for the output weight vector (1-cycle latency). |
| `l2_weight_we_o` | OUT | `L2_WEIGHT_BANK`| Mask propagated to the L1 buffer (used as write enable). |
| `l2_weight_data_o` | OUT | `BYTE_W` [16]| Processed 16x8-bit weight vector feeding the compute engine. |

- - -
# Memory Subsystem Top-Level Interface Details

The `memory_top` module aggregates all L1 and L2 storage components. It features three primary interface domains: Ingress (DMA), Control (CSU), and Egress (Compute).

## 1. System DMA Interface (L2 Ingress)
Used by the external DMA controller to stage data into the Global Buffers.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_ifmap_en_i` | IN | 1 | Enable IFMap L2 loading. |
| `dma_ifmap_wdata_i`| IN | `BYTE_W` [23]| 23-byte vectorized IFMap input. |
| `dma_wgt_en_i` | IN | 1 | Enable Weight L2 loading. |
| `dma_wgt_wdata_i` | IN | `BYTE_W` [16]| 16-byte vectorized Weight input. |
| `dma_bias_en_i` | IN | 1 | Enable Bias L2 loading (Scalar). |
| `dma_bias_wdata_i` | IN | `WORD_W` (32)| 32-bit scalar bias input. |

## 2. CSU Control Interface (Task Management)
Used by the Control and Status Unit to orchestrate dataflow and addressing.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `csu_ifmap_sel_i` | IN | 1 | Ping-Pong selector for IFMap L2 clusters. |
| `csu_l1_ifmap_pop_i`| IN | 1 | Trigger for L1 IFMap window shift/skew. |
| `csu_l1_wgt_pop_i` | IN | 1 | Trigger for L1 Weight skew delivery. |
| `csu_ofmap_wr_en_i` | IN | 1 | Write-back enable for systolic results. |
| `csu_wb_col_mask_i` | IN | `16` | Operand isolation mask for OFMap reassembly. |

## 3. Compute Engine Interface (To Systolic Array)
The "Wavefront" output feeding the processing element grid.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `ifmap_valid_o` | OUT | 1 [16] | Staggered valid signals for Array West edge. |
| `ifmap_data_o` | OUT | `BYTE_W` [16]| Staggered IFMap data (Wavefront). |
| `weight_valid_o` | OUT | 1 [16] | Staggered valid signals for Array North edge. |
| `weight_data_o` | OUT | `BYTE_W` [16]| Staggered Weight data (Wavefront). |
| `bias_data_o` | OUT | `WORD_W` [16]| Parallel bias vector for serial injection. |
