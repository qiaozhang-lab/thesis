# Hardware/CSU/Interface

- - -
# Table of Contents
- [Hardware/CSU/Interface](#hardwarecsuinterface)
- [Table of Contents](#table-of-contents)
- [Bias AGU Port Interface Details](#bias-agu-port-interface-details)
  - [1. Configuration \& CSU Control](#1-configuration--csu-control)
  - [2. Memory Subsystem Interface](#2-memory-subsystem-interface)
- [IFMap AGU Port Interface Details](#ifmap-agu-port-interface-details)
  - [1. Task Configuration (CSU Shadow Registers)](#1-task-configuration-csu-shadow-registers)
  - [2. Synchronization \& Flow Control](#2-synchronization--flow-control)
  - [3. L2 SRAM Interface (Source)](#3-l2-sram-interface-source)
- [Weight AGU Port Interface Details](#weight-agu-port-interface-details)
  - [1. Configuration \& Task Control](#1-configuration--task-control)
  - [2. Synchronization Interface](#2-synchronization-interface)
  - [3. Output Signals](#3-output-signals)
- [Write-Back AGU Port Interface Details](#write-back-agu-port-interface-details)
  - [1. Task Configuration (Shadow Registers)](#1-task-configuration-shadow-registers)
  - [2. Compute Core Handshake](#2-compute-core-handshake)
  - [3. Buffer Interface (L2 OFMap)](#3-buffer-interface-l2-ofmap)
  - [4. Status Feedback](#4-status-feedback)
- [Pooling Unit Port Interface Details](#pooling-unit-port-interface-details)
  - [1. Control \& Parameter Interface](#1-control--parameter-interface)
  - [2. Source Interface (OFMap Buffer)](#2-source-interface-ofmap-buffer)
  - [3. Export Interface (To External DMA)](#3-export-interface-to-external-dma)
- [External Write-Back AGU Port Interface Details](#external-write-back-agu-port-interface-details)
  - [1. Configuration \& Task Control](#1-configuration--task-control-1)
  - [2. System DMA Handshake](#2-system-dma-handshake)
  - [3. Internal Buffer Interface (L2 OFMap)](#3-internal-buffer-interface-l2-ofmap)
  - [4. Status Feedback](#4-status-feedback-1)
- [CSU Central Register File Interface Details](#csu-central-register-file-interface-details)
  - [1. CPU Bus Interface (Host Side)](#1-cpu-bus-interface-host-side)
  - [2. Hardware Feedback Interface (Internal)](#2-hardware-feedback-interface-internal)
  - [3. Control Dispatch](#3-control-dispatch)
- [CSU Main FSM Port Interface Details](#csu-main-fsm-port-interface-details)
  - [1. Global Control \& Task Interface](#1-global-control--task-interface)
  - [2. L1 Memory Handshake](#2-l1-memory-handshake)
  - [3. Compute Core Interface](#3-compute-core-interface)
- [CSU Top-Level Port Interface Details](#csu-top-level-port-interface-details)
  - [1. Host Interface (CSR Access)](#1-host-interface-csr-access)
  - [2. Compute Engine Interface](#2-compute-engine-interface)
  - [3. External DMA Interface (Egress)](#3-external-dma-interface-egress)
  - [4. L1/L2 Memory Handshakes](#4-l1l2-memory-handshakes)

- - -
# Bias AGU Port Interface Details

## 1. Configuration & CSU Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i` | IN | 1 | Clock and asynchronous active-low reset. |
| `reg_bias_base_addr_i`| IN | `L2_BIAS_AW` | Base address in L2 Bias SRAM to fetch from. |
| `bias_fetch_start_i` | IN | 1 | Trigger pulse from the CSU to start an atomic fetch. |
| `bias_fetch_done_o`  | OUT| 1 | Completion pulse indicating the vector was moved. |

## 2. Memory Subsystem Interface
| Interface Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| **L2 Interface** | MASTER| - | Source: L2 Global Bias Buffer. |
| `agu_l2_bias_rd_en_o`| OUT | 1 | Read enable strobe sent to L2 Bias SRAM. |
| `agu_l2_bias_rd_addr_o`| OUT | `L2_BIAS_AW` | Address sent to L2 (Directly follows base address). |
| **L1 Interface** | MASTER| - | Destination: L1 Local Bias Buffer. |
| `agu_l1_bias_push_o` | OUT | 1 | Write enable/push strobe sent to the L1 FIFO. |
| `l1_bias_full_i` | IN | 1 | Backpressure from L1; stalls the AGU if buffer is full. |

- - -
# IFMap AGU Port Interface Details

## 1. Task Configuration (CSU Shadow Registers)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `start_pulse_i` | IN | 1 | Trigger to start the addressing sequence for a new tile. |
| `ifmap_base_addr_i`| IN | `L2_IFMAP_AW` | Starting address of the feature map in L2 SRAM. |
| `fc_mode_i` | IN | 1 | `1`: Linear stream (FC), `0`: Windowed stream (CONV). |
| `k_h_i` | IN | 8 | Kernel Height ($K_H$). |
| `ic_num_i` | IN | 16 | Total Input Channels to process. |
| `is_multi_ic_i` | IN | 1 | `1`: Enable IC Barrier synchronization (3D Conv). |

## 2. Synchronization & Flow Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l1_ifmap_almost_full_i`| IN | 1 | Backpressure from L1. If High, AGU stalls L2 reads. |
| `ctrl_switch_pulse_i` | IN | 1 | Release signal for the IC barrier (from Top FSM). |
| `agu_switch_ready_o` | OUT | 1 | Signal indicating AGU is waiting at the IC barrier. |
| `compute_cnt_i` | IN | 16 | Current compute iteration (used for 2D backtracking calculation). |
| `agu_ifmap_done_o` | OUT | 1 | Pulse: Entire tile fetch operation is complete. |

## 3. L2 SRAM Interface (Source)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_ifmap_rd_en_o` | OUT | 1 | Read enable strobe for L2 Global Buffer. |
| `l2_ifmap_addr_o` | OUT | `L2_IFMAP_AW` | Generated read address. |

- - -
# Weight AGU Port Interface Details

## 1. Configuration & Task Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `start_pulse_i` | IN | 1 | Global trigger pulse to start the AGU task. |
| `is_multi_ic_i` | IN | 1 | `1`: Enable IC Barrier logic for 3D Conv. `0`: Disable for FC/2D. |
| `wgt_base_addr_i`| IN | `L2_WEIGHT_AW` | Starting address of the weight tile in L2. |
| `win_fetch_len_i`| IN | 16 | Number of elements to fetch per channel ($K \times K$). |
| `ic_num_i` | IN | 16 | Total Input Channels (IC) in this tile. |

## 2. Synchronization Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `ctrl_switch_pulse_i` | IN | 1 | Barrier release pulse from the Top FSM. |
| `l1_wgt_almost_full_i`| IN | 1 | Stall signal from L1 Weight FIFO. |
| `agu_switch_ready_o` | OUT | 1 | High when AGU is stalled at a barrier. |

## 3. Output Signals
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l2_wgt_rd_en_o` | OUT | 1 | L2 Weight SRAM Read Enable. |
| `l2_wgt_addr_o` | OUT | `L2_WEIGHT_AW` | Generated Weight Address. |
| `agu_wgt_done_o` | OUT | 1 | Pulse: All weights for the tile have been fetched. |

- - -
# Write-Back AGU Port Interface Details

## 1. Task Configuration (Shadow Registers)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i` | IN | 1 | Clock and asynchronous active-low reset. |
| `start_pulse_i` | IN | 1 | Trigger pulse from the CSU to enter write-back mode for a new tile. |
| `tile_h_i` | IN | 4 | Number of valid rows in the current tile (Supports partial tiles). |

## 2. Compute Core Handshake
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `final_valid_i` | IN | 1 | Data strobe from the Deskew FIFO. High when a full row is ready. |

## 3. Buffer Interface (L2 OFMap)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `buf_wr_en_o` | OUT | 1 | Write enable for the 16x16 OFMap Scratchpad. |
| `buf_addr_o` | OUT | 4 | Decremental row address pointer (Spatial normalization). |

## 4. Status Feedback
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_buf_done_o` | OUT | 1 | Pulse: Indicates the 16x16 buffer has been fully populated. |

- - -
# Pooling Unit Port Interface Details

## 1. Control & Parameter Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | System clock and asynchronous active-low reset. |
| `pool_start_i` | IN | 1 | Trigger to start processing a spatial tile. |
| `is_odd_row_i` | IN | 1 | `0`: Even row (Store to line buffer); `1`: Odd row (Perform reduction & export). |
| `pool_type_i` | IN | 1 | `0`: MAX Pooling; `1`: AVERAGE Pooling (Right-shift reduction). |
| `activate_row_i` | IN | 16 | Dynamic row boundary (Number of active output channels). |
| `activate_col_i` | IN | 16 | Dynamic column boundary (Effective pixels after horizontal reduction). |

## 2. Source Interface (OFMap Buffer)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `buf_rd_en_o` | OUT | 1 | Read enable for the L2 OFMap scratchpad. |
| `buf_rd_addr_o` | OUT | 4 | Row address (OC index) for the OFMap buffer. |
| `buf_rd_data_i` | IN | `BYTE_W` [16]| 16-pixel parallel vector from the OFMap buffer. |

## 3. Export Interface (To External DMA)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `pool_to_ext_req_o`| OUT | 1 | Pulse: Signals the DMA to start a write-back burst to DRAM. |
| `pool_out_valid_o` | OUT | 1 | High when valid 8-pixel pooled data is on the output bus. |
| `pool_out_data_o` | OUT | `BYTE_W` [8]| The resulting 8-pixel reduced vector. |
| `pool_out_oc_idx_o`| OUT | 4 | Current Output Channel (OC) index for the valid data. |
| `pool_done_o` | OUT | 1 | Pulse: Entire tile pooling operation completed. |

- - -
# External Write-Back AGU Port Interface Details

## 1. Configuration & Task Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i` | IN | 1 | Clock and asynchronous active-low reset. |
| `task_start_i` | IN | 1 | **Global Reset:** Clears persistent row counters for a new Layer/Tile. |
| `burst_req_i` | IN | 1 | **Burst Trigger:** Starts a single DMA transfer sequence. |
| `burst_len_i` | IN | 5 | Number of rows in the current burst (e.g., 1 or 16). |
| `wb_ext_saddr_i` | IN | 32 | Base start address in external DRAM. |
| `wb_ext_lstride_i` | IN | 32 | **Line Stride:** Offset (in bytes) between consecutive rows in DRAM. |

## 2. System DMA Handshake
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_ready_i` | IN | 1 | Ready signal from the External DMA Controller (Backpressure). |
| `dma_valid_o` | OUT | 1 | Valid strobe indicating data and address are stable. |
| `dma_addr_o` | OUT | 32 | **Calculated DRAM Address:** Target row pointer in system memory. |

## 3. Internal Buffer Interface (L2 OFMap)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `buf_rd_en_o` | OUT | 1 | Read enable for the L2 OFMap Scratchpad. |
| `buf_rd_addr_o` | OUT | 4 | 4-bit row index for the local 16x16 buffer. |

## 4. Status Feedback
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `agu_ext_done_o` | OUT | 1 | Pulse: Indicates the current burst transfer is completed. |

- - -
# CSU Central Register File Interface Details

## 1. CPU Bus Interface (Host Side)
This interface is typically connected to an AXI-Lite or APB slave bridge.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `cpu_we_i` | IN | 1 | Write Enable. |
| `cpu_addr_i` | IN | 7 | Register address (Word-aligned, e.g., 0x00, 0x04...0x54). |
| `cpu_wdata_i` | IN | 32 | Write data bus. |
| `cpu_rdata_o` | OUT | 32 | Read data bus (Combinational). |

## 2. Hardware Feedback Interface (Internal)
Real-time status signals from the Compute Engine and AGUs.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `hw_busy_i` | IN | 1 | High when the accelerator is executing a task. |
| `hw_compute_cnt_i`| IN | 16 | Current compute iteration progress. |
| `hw_tile_cnt_i` | IN | 16 | Current tile progress. |
| `hw_ic_cnt_i` | IN | 16 | Current input channel progress. |
| `hw_tile_done_i` | IN | 1 | Pulse: Single tile completed. |
| `hw_layer_done_i` | IN | 1 | Pulse: Entire layer (all tiles) completed. |

## 3. Control Dispatch
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `update_active_o` | OUT | 1 | Pulse: Indicates the Active Bank has just been refreshed. |
| `active_cfg_o` | OUT | struct | `csu_cfg_t` struct containing the currently executing parameters. |

- - -
# CSU Main FSM Port Interface Details

## 1. Global Control & Task Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `start_pulse_i` | IN | 1 | Triggers the FSM from IDLE to RELOAD. |
| `fc_mode_i` | IN | 1 | `1`: FC, `0`: CONV. |
| `is_multi_ic_i` | IN | 1 | Enables Input Channel barrier logic. |
| `busy_o` | OUT | 1 | High when hardware is executing a task. |

## 2. L1 Memory Handshake
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l1_xxxx_empty_i` | IN | 1 | Status flags from IFMap/Weight/Bias buffers. |
| `l1_xxxx_pop_o` | OUT | 1 | Pop strobes to advance L1 FIFOs/Skew engines. |
| `l1_xxxx_reload_o` | OUT | 1 | Triggers L1 pointer resets. |

## 3. Compute Core Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `compute_preload_o`| OUT | 1 | Triggers weight stationary latching in PEs. |
| `compute_drain_o` | OUT | 1 | Triggers vertical daisy-chain draining. |
| `compute_wb_start_o`| OUT | 1 | Triggers Level-3 AGU for DRAM write-back. |
| `compute_wb_done_i` | IN | 1 | Status from Level-3 AGU. |

- - -
# CSU Top-Level Port Interface Details

## 1. Host Interface (CSR Access)
Standard 32-bit register interface for CPU/Software control.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `cpu_we_i` | IN | 1 | Write Enable for register configuration. |
| `cpu_addr_i` | IN | 7 | 7-bit word-aligned address (0x00 - 0x54). |
| `cpu_wdata_i` | IN | 32 | Write data bus. |
| `cpu_rdata_o` | OUT | 32 | Read data bus (Telemetry and configuration). |

## 2. Compute Engine Interface
Direct control and data-path signals for the Systolic Array and PPU.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `compute_preload_o`| OUT | 1 | Trigger for weight/bias stationary preloading. |
| `compute_drain_o` | OUT | 1 | Trigger for vertical result extraction. |
| `fc_mode_o` | OUT | 1 | `1`: FC Mode, `0`: CONV Mode. |
| `compute_final_data_i`| IN | `BYTE_W` [16]| Deskewed 8-bit result vector from Compute Core. |

## 3. External DMA Interface (Egress)
Interface for exporting finalized results to System DRAM.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_ext_ready_i` | IN | 1 | Backpressure from system DMA. |
| `dma_ext_valid_o` | OUT | 1 | Data valid for DRAM write-back. |
| `dma_ext_addr_o` | OUT | 32 | Calculated target DRAM physical address. |
| `dma_ext_wdata_o` | OUT | `BYTE_W` [16]| Finalized 16-pixel (or 8-pixel pooled) vector. |

## 4. L1/L2 Memory Handshakes
Control signals for the hierarchical memory subsystem.
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `l1_xxxx_pop_o` | OUT | 1 | Pop strobes to L1 Skew Engines/FIFOs. |
| `csu_l2_xxxx_rd_en_o`| OUT | 1 | Read enables to L2 Global Buffers. |
| `irq_o` | OUT | 1 | Interrupt pulse on Tile or Layer completion. |

