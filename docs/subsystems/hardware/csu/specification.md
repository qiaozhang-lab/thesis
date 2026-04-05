# Hardware/CSU/Specification

- - -
# Table of COntents
- [Hardware/CSU/Specification](#hardwarecsuspecification)
- [Table of COntents](#table-of-contents)
- [Hardware Specification: `csu_agu_bias.sv`](#hardware-specification-csu_agu_biassv)
  - [1. Parameters \& Constants](#1-parameters--constants)
  - [2. Performance Metrics](#2-performance-metrics)
  - [3. Power Management](#3-power-management)
- [Hardware Specification: `csu_agu_ifmap.sv`](#hardware-specification-csu_agu_ifmapsv)
  - [1. Timing Characteristics](#1-timing-characteristics)
  - [2. Resource Mapping](#2-resource-mapping)
  - [3. Logic Dependencies](#3-logic-dependencies)
- [Hardware Specification: `csu_agu_weight.sv`](#hardware-specification-csu_agu_weightsv)
  - [1. Parameters \& Bit-Widths](#1-parameters--bit-widths)
  - [2. Port Definitions](#2-port-definitions)
  - [3. Performance Metrics](#3-performance-metrics)
- [Hardware Specification: `csu_wb_agu_to_buf.sv`](#hardware-specification-csu_wb_agu_to_bufsv)
  - [1. Parameters](#1-parameters)
  - [2. Latency \& Throughput](#2-latency--throughput)
  - [3. Truth Table (State Logic)](#3-truth-table-state-logic)
- [Hardware Specification: `csu_pooling_unit.sv`](#hardware-specification-csu_pooling_unitsv)
  - [1. Parameters \& Precision](#1-parameters--precision)
  - [2. Performance Metrics](#2-performance-metrics-1)
  - [3. Power Optimization](#3-power-optimization)
- [Hardware Specification: `csu_wb_agu_to_ext.sv`](#hardware-specification-csu_wb_agu_to_extsv)
  - [1. Operational Parameters](#1-operational-parameters)
  - [2. Timing and Throughput](#2-timing-and-throughput)
  - [3. Power Optimization](#3-power-optimization-1)
- [Hardware Specification: `csu_regfile.sv`](#hardware-specification-csu_regfilesv)
  - [1. Register Map](#1-register-map)
  - [2. Timing](#2-timing)
- [Hardware Specification: `csu_main_fsm.sv`](#hardware-specification-csu_main_fsmsv)
  - [1. Parameters \& Timing Constants](#1-parameters--timing-constants)
  - [2. Control Logic Mapping](#2-control-logic-mapping)
  - [3. Performance Characteristics](#3-performance-characteristics)
  - [4. Reset Strategy](#4-reset-strategy)
- [Hardware Specification: `csu_top.sv`](#hardware-specification-csu_topsv)
  - [1. Design Parameters](#1-design-parameters)
  - [2. Pipeline Latencies](#2-pipeline-latencies)
  - [3. Power Management](#3-power-management-1)

- - -
# Hardware Specification: `csu_agu_bias.sv`

## 1. Parameters & Constants
- **L2_BIAS_AW:** Address width for L2 Bias SRAM (defined in `def_memory.sv`).
- **Data Pattern:** Single-cycle Parallel Vector Fetch.

## 2. Performance Metrics
| Metric | Cycles | Description |
| :--- | :--- | :--- |
| **Minimum Latency** | 1 cycle | Time from `start` to `done` if L1 is ready. |
| **Throughput** | 1 Vector/Trigger| Atomic operation. |
| **Frequency Target**| 1.2 GHz | Optimized with minimal logic depth. |

## 3. Power Management
- The logic remains in `ST_IDLE` with static outputs for the majority of the operation time.
- All strobes are gated by the `ST_FETCH` state to prevent unnecessary switching in the memory subsystem.

- - -
# Hardware Specification: `csu_agu_ifmap.sv`

## 1. Timing Characteristics
- **Read Latency:** The AGU drives the address combinationally in the same cycle `l2_ifmap_rd_en_o` is asserted.
- **Throughput:** Capable of generating 1 unique L2 address per clock cycle (100% duty cycle if L1 is not full).
- **Frequency:** Targeted for 1.2GHz operation (minimal logic depth in the `current_addr` incrementer).

## 2. Resource Mapping
- **L2_IFMAP_AW:** Sized according to the global memory definitions (typically 10-12 bits).
- **Counters:** 32-bit `win_cnt` and `target_len` to support extremely large feature map tiles or FC vectors.

## 3. Logic Dependencies
The AGU depends on the `compute_cnt_i` provided by the Compute Controller to determine the correct offset for convolution row sliding.

- - -
# Hardware Specification: `csu_agu_weight.sv`

## 1. Parameters & Bit-Widths
| Parameter | Width | Description |
| :--- | :--- | :--- |
| `L2_WEIGHT_AW` | Variable | Bits required to index the L2 Weight SRAM. |
| `HALFWORD_W` | 16-bit | Width for iteration counters and lengths. |

## 2. Port Definitions
- **Task Config:** Inputs to define the tile base address, window length ($K \times K$), and total input channels.
- **Sync Ports:** `ctrl_switch_pulse_i` (Barrier release) and `l1_wgt_almost_full_i` (Backpressure).
- **Producer Port:** Memory read enables and 16-bit addresses for L2 Weight Buffer.
- **Status Ports:** Done signals for individual channels and the total tile task.

## 3. Performance Metrics
- **Address Generation:** 1 address per clock cycle (Peak).
- **Re-trigger Latency:** 1 cycle between `IDLE` and `FETCH_WIN`.
- **Target Frequency:** 1.2 GHz on standard cell libraries.

- - -
# Hardware Specification: `csu_wb_agu_to_buf.sv`

## 1. Parameters
- **Memory Depth:** Fixed at 16 (matches `SYSTOLIC_ARRAY_H`).
- **Address Width:** 4-bit (`3:0`).

## 2. Latency & Throughput
| Metric | Cycles | Description |
| :--- | :--- | :--- |
| **Address Setup** | 0 | Address is available immediately on `final_valid_i`. |
| **Throughput** | 1 Row/Cycle | Supports back-to-back row writes from the Compute Core. |
| **Done Pulse** | 1 | Asserts on the final cycle of the 16th row write. |

## 3. Truth Table (State Logic)
| `start_pulse_i` | `final_valid_i` | `buf_addr_o` | Action |
| :---: | :---: | :---: | :--- |
| 1 | X | 15 | Reset and Load Initial Address |
| 0 | 1 | $Prev - 1$ | Commit Row and Decrement |
| 0 | 0 | $Prev$ | Idle / Hold Address |

- - -
# Hardware Specification: `csu_pooling_unit.sv`

## 1. Parameters & Precision
| Parameter | Value | Description |
| :--- | :--- | :--- |
| **Precision** | 8-bit | Signed `BYTE_W` support. |
| **Input Width** | 16 pixels | From L2 OFMap Scratchpad. |
| **Output Width** | 8 pixels | Post-reduction vector. |
| **Line Buffer** | 128 Bytes | 16 channels * 8 pixels * 1 byte. |

## 2. Performance Metrics
- **Cycles per Row:** 16 cycles (One cycle per Output Channel).
- **Latency:** 1 cycle (SRAM read) + 1 cycle (Reduction logic) = 2 cycles total.
- **Throughput:** 8 pixels per cycle during export phase (Odd rows).

## 3. Power Optimization
- **Operational Isolation:** Out-of-boundary pixels are masked to `0` to stop switching activity in the reduction tree.
- **Clock Gating (Potential):** The `line_buf` is only updated when `process_q` is active, minimizing register toggling.

- - -
# Hardware Specification: `csu_wb_agu_to_ext.sv`

## 1. Operational Parameters
| Parameter | Value | Description |
| :--- | :--- | :--- |
| **Max Burst Length** | 16 Rows | Constrained by L2 Buffer depth. |
| **Address Precision** | 32-bit | Matches system DRAM addressing. |
| **Global Count** | 16-bit | Supports tasks up to 65,536 rows per layer. |

## 2. Timing and Throughput
- **Throughput:** 1 Row (vector) per cycle (under ideal `dma_ready` conditions).
- **Latency:** 1 cycle (SRAM Read) + 1 cycle (Output Mux) = 2 cycles total from `burst_req` to first `valid`.
- **Clock Speed:** Designed for high-speed operation (Minimal combinational logic in the address multiplier).

## 3. Power Optimization
- The address multiplier and DRAM address bus only toggle when `dma_valid_o && dma_ready_i` is true.
- The state machine remains in `ST_IDLE` when the compute engine or pooling unit is busy.

- - -
# Hardware Specification: `csu_regfile.sv`

## 1. Register Map
| Address | Name | Bits | Description |
| :--- | :--- | :--- | :--- |
| **0x00** | GLOBAL_CTRL | [7:0] | GCTRL (Start, Mode, etc.) |
| | | [8] | **Update Pending Flag** (Bank Swap Request) |
| **0x04** | GLOBAL_STATUS| [0] | Hardware Busy (Read-Only) |
| | | [1] | Tile Done IRQ (W1C) |
| | | [2] | Layer Done IRQ (W1C) |
| **0x08** | TILE_CFG | [15:0] | Total Tile Number |
| | | [31:16]| **Read:** Hardware Compute Progress |
| **0x0C** | IC_CFG | [15:0] | Total Input Channel Number |
| | | [31:16]| **Read:** Hardware IC Progress |
| **0x10** | MASK_CFG | [15:0] | Row Mask |
| | | [31:16]| Column Mask [15:0] |
| **0x14** | BANK_CFG | [6:0] | Selectors (ifmap, ofmap, dma, bias) |
| | | [30:24]| Column Mask [22:16] |
| **0x20** | IFMAP_BASE | [31:0] | L2 IFMap Base Address |
| **0x24** | WGT_BASE | [31:0] | L2 Weight Base Address |
| **0x28** | BIAS_BASE | [31:0] | L2 Bias Base Address |
| **0x30** | GEOM_CFG | [31:0] | {Tile_H, Tile_W, K_H, K_W} |
| **0x48** | WB_SADDR | [31:0] | External DRAM Start Address |
| **0x54** | WB_LSTRIDE | [31:0] | External DRAM Line Stride |

## 2. Timing
- **Read Latency:** 0 cycles (Combinational read-out).
- **Write Latency:** 1 cycle (Registered into Pending Bank).
- **Update Latency:** 1 cycle after `hw_busy_i` drops.

- - -
# Hardware Specification: `csu_main_fsm.sv`

## 1. Parameters & Timing Constants
| Constant | Value | Description |
| :--- | :--- | :--- |
| `COMPUTE_DRAIN_NUM` | `BANK_NUM_H` (16) | Vertical drain latency. |
| `PRELOAD_WAIT_NUM` | `BANK_NUM_H` (16) | Serial preloading latency. |
| `more_cycles2win_num`| `BANK_NUM_W - 1` | Extra cycles to clear systolic pipeline. |

## 2. Control Logic Mapping
- **CONV Mode:** Driven by `conv_win_has_fed_i`. The FSM tracks the completion of the $K \times K$ sliding window.
- **FC Mode:** Driven by `fc_cycles_num_i`. The FSM runs a simple linear counter.

## 3. Performance Characteristics
- **State Transition Latency:** 1 clock cycle.
- **Throughput:** Zero-bubble transition from `WB` back to `WAIT_DATA` for back-to-back tiles within a layer.
- **Target Frequency:** 1.2 GHz.

## 4. Reset Strategy
- **Asynchronous Reset:** `rst_async_n_i` clears all counters and returns the machine to `ST_IDLE`.
- **Local Resets:** Counters for `drain`, `preload`, and `compute` are automatically cleared when exiting their respective states.

- - -
# Hardware Specification: `csu_top.sv`

## 1. Design Parameters
- **Clock Domain:** Single synchronous `clk_i`.
- **Target Frequency:** 1.2 GHz (16nm process).
- **Address Space:** 7-bit (up to 128 bytes of CSRs).

## 2. Pipeline Latencies
| Path | Cycles | Description |
| :--- | :--- | :--- |
| **CSR Read** | 0 | Combinational read-out. |
| **Task Start** | 2 | Latency from `cpu_we` to `agu_start`. |
| **Write-back** | 16+ | Variable based on `activate_row` and `dma_ready`. |

## 3. Power Management
- **L1 Column Masking:** Dynamically gates up to 16 columns of the systolic array via thermometer-coded masks.
- **Sub-module Gating:** AGUs and Pooling units are strictly FSM-gated, remaining in IDLE when not in use.
