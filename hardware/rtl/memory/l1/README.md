# L1 Memory Subsystem for CNN Accelerator

## Overview
The L1 Memory Subsystem acts as the high-bandwidth data provider for a 16x16 Heterogeneous Systolic Array. It translates flat data from L2 SRAM into skewed wavefronts and strictly manages the Output-Stationary (OS) Tiling logic. It handles the sliding window for Convolutional (CONV) layers and the combinatorial broadcast for Fully-Connected (FC) layers, ensuring zero-bubble execution and perfect temporal alignment.

## Core Architectural Features
- **2D Sliding Window**: Integrated Line Buffer with Shift-Left and Drop semantics for seamless convolution.
- **Heterogeneous Wavefront Skewing**:
  - In **CONV Mode**: Converts dense L2 vectors into diagonal wavefronts, aligning with the systolic propagation delay.
  - In **FC Mode**: Bypasses the skew logic to support 1D feature broadcast, executing a full 16-element tile in parallel.
- **Zero-Bubble Drain Control**: A mathematically calibrated `TILE_FLUSH` FSM strictly guarantees that the 32-bit Partial Sums (Psums) are safely drained from the systolic array only when the final wavefront tail has fully latched, preventing premature data loss.
- **Unified Vertical Bias Preload**: Latches 32-bit biases and sequences them down the vertical drain chain, eliminating massive global routing congestion.

## Module Hierarchy
- `l1_memory_top.sv` (Top Level)
    - `l1_agu_control.sv` (FSM, Tiling Logic, Zero-Bubble Drain Control & Address Generation)
    - `l1_bias_buffer.sv` (Bias Latching and Serial Injection)
    - `l1_weight_skew.sv` (Weight Skewing & FC Phase Alignment)
    - `l1_ifmap_line_skew.sv` (Line Buffer & IFMap Skewing / Broadcast)

## Major Interfaces
### Global Signals
| Port | Dir | Description |
|:---:|:---:|:---|
| `clk_i` | In | Global Clock |
| `rst_async_n_i` | In | Asynchronous Reset (Active Low) |

### Configuration (CSR)
| Port | Dir | Description |
|:---:|:---:|:---|
| `fc_mode_i` | In | 1: Fully-Connected Mode, 0: Convolution Mode |
| `kernel_k_i` | In | Kernel size (e.g., 5 for 5x5, 1 for 1x1) |
| `c_in_i` | In | Number of input channels |
| `img_w_i` | In | Input Feature Map spatial width |
| `out_dim_i` | In | Output Feature Map dimension (Width) |
| `start_compute_pulse_i` | In | Pulse to initiate the AGU state machine |

### Output to Systolic Array (Compute Top)
| Port | Description |
|:---|:---|
| `ifmap_data_o[15:0]` | Skewed or Broadcasted Input Feature Map data |
| `weight_data_o[15:0]` | Skewed or Parallel Weight data |
| `bias_data_o[15:0]` | Latched Bias data for vertical preloading |
| `l1_array_drain_en_o` | Precise 16-cycle pulse to trigger Psum extraction |
| `mac_done_pulse_o` | Indicates the completion of all tiles in the current layer |

## Latency Protocol
- **SRAM Read Alignment**: The internal AGU controls (`drop_en`, `shift_left_en`, `skew_en`) are delayed by 1 cycle (`_d1`) to perfectly match the synchronous read latency of the L2 SRAM.
- **Array Flush Latency**: The FSM automatically halts for **17 cycles** in CONV mode (or **1 cycle** in FC mode) after issuing the last data word, ensuring the deep pipeline has safely processed the wavefront before draining.
