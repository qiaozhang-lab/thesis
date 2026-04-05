# Hardware/CSU/Architecture

- - -
# Table of Contents
- [Hardware/CSU/Architecture](#hardwarecsuarchitecture)
- [Table of Contents](#table-of-contents)
- [Bias AGU Architecture](#bias-agu-architecture)
  - [State Machine Logic](#state-machine-logic)
  - [Design Philosophy](#design-philosophy)
- [IFMap AGU Architecture](#ifmap-agu-architecture)
  - [1. Addressing Modes](#1-addressing-modes)
    - [Fully Connected (FC) Mode](#fully-connected-fc-mode)
    - [2.D Convolution (Single-IC)](#2d-convolution-single-ic)
    - [3.D Convolution (Multi-IC Barrier)](#3d-convolution-multi-ic-barrier)
  - [2. Finite State Machine (FSM)](#2-finite-state-machine-fsm)
- [Weight AGU Architecture](#weight-agu-architecture)
  - [FSM States](#fsm-states)
  - [The Barrier Mechanism](#the-barrier-mechanism)
- [Write-Back AGU Architecture](#write-back-agu-architecture)
  - [Spatial Normalization Logic](#spatial-normalization-logic)
  - [Termination Logic](#termination-logic)
- [Pooling Unit Architecture](#pooling-unit-architecture)
  - [1. Dual-Stage Reduction](#1-dual-stage-reduction)
  - [2. Dynamic Boundary Support](#2-dynamic-boundary-support)
  - [3. Average vs Max Logic](#3-average-vs-max-logic)
  - [4. Pipeline Flow](#4-pipeline-flow)
- [External Write-Back AGU Architecture](#external-write-back-agu-architecture)
  - [1. Addressing Math](#1-addressing-math)
  - [2. Finite State Machine (FSM)](#2-finite-state-machine-fsm-1)
  - [3. Handshake and Pipeline Logic](#3-handshake-and-pipeline-logic)
- [CSU Register File Architecture](#csu-register-file-architecture)
  - [1. Shadow Buffering Logic](#1-shadow-buffering-logic)
  - [2. Bank Promotion (Atomic Swap)](#2-bank-promotion-atomic-swap)
  - [3. Real-Time Telemetry Mapping](#3-real-time-telemetry-mapping)
- [CSU Main FSM Architecture](#csu-main-fsm-architecture)
  - [State Definitions](#state-definitions)
  - [Systolic Timing Logic](#systolic-timing-logic)
  - [Multi-IC Barrier Mechanism](#multi-ic-barrier-mechanism)
- [CSU Architecture \& Dataflow](#csu-architecture--dataflow)
  - [1. The Configuration Plane](#1-the-configuration-plane)
  - [2. The Egress (Write-Back) Pipeline](#2-the-egress-write-back-pipeline)
  - [3. Barrier Synchronization](#3-barrier-synchronization)

- - -
# Bias AGU Architecture

The module is implemented as a lightweight 2-state Finite State Machine (FSM).

## State Machine Logic
- **ST_IDLE:** The default quiescent state. It monitors the `bias_fetch_start_i` trigger.
- **ST_FETCH:** The operational state. It drives the L2 address bus and read-enable. Because the data movement is a single-vector parallel fetch, the FSM transitions back to `ST_IDLE` as soon as the L1 `full` flag is low.

## Design Philosophy
- **Stateless Addressing:** To reduce register count and logic depth, the AGU does not maintain a local address counter. It assumes the CSU provides the correct base address for the specific Tile being processed.
- **Combinational Assignment:** The control signals (`rd_en` and `push`) are derived combinationally from the FSM state and the L1 status, ensuring the transfer happens in the minimum number of clock cycles possible.

- - -
# IFMap AGU Architecture

The IFMap AGU operates as a state-machine-driven pointer generator with built-in neural network geometry awareness.

## 1. Addressing Modes
The logic dynamically calculates the `start_addr` and `target_len` based on the operational mode:

### Fully Connected (FC) Mode
The AGU treats the L2 buffer as a linear array, fetching `fc_len_i` rows sequentially from the base address.

### 2.D Convolution (Single-IC)
- **First Iteration (`compute_cnt == 0`):** Fetches $K_H$ rows to fill the initial L1 window.
- **Subsequent Iterations:** Fetches exactly **one** new row. The address is calculated as:
  `base_addr + k_h + current_iteration - 1`. This effectively implements sliding window backtracking in hardware.

### 3.D Convolution (Multi-IC Barrier)
When `is_multi_ic_i` is active, the AGU fetches the rows for one channel, then enters a `ST_WAIT_SWITCH` state. It acts as a **Barrier**: the AGU stops until the Compute Engine finishes processing the current channel volume and sends a `ctrl_switch_pulse_i`.

## 2. Finite State Machine (FSM)
- **ST_IDLE:** Awaiting task parameters.
- **ST_FETCH_WIN:** Active addressing state. Monitors the L1 `almost_full` flag to prevent buffer overflow.
- **ST_WAIT_SWITCH:** Barrier synchronization state. Used to align input channel traversals.

- - -
# Weight AGU Architecture

The Weight AGU is implemented as a 3-state Finite State Machine (FSM) designed to decouple memory access from compute execution.

## FSM States
1. **IDLE:** The default state. It latches the base address and task parameters upon receiving a `start_pulse_i`.
2. **FETCH_WIN:** The active streaming state. It generates incremental addresses for the L2 SRAM and monitors the L1 buffer's capacity.
3. **WAIT_SWITCH:** The "Barrier" state. In 3D convolution mode (`is_multi_ic_i`), the AGU pauses here after fetching one channel's worth of weights ($K \times K$). It waits for a release pulse from the Top FSM.

## The Barrier Mechanism
In 3D convolutions, weights for Channel $N+1$ should not occupy the L1 buffer until the Systolic Array has finished using the weights for Channel $N$.
- The AGU tracks the `win_cnt`.
- When `win_cnt == win_fetch_len_i`, it enters `WAIT_SWITCH`.
- The Top FSM pulses `ctrl_switch_pulse_i` only when the Processing Elements (PEs) are ready for new weights, releasing the AGU back to the `FETCH_WIN` state.

- - -
# Write-Back AGU Architecture

## Spatial Normalization Logic
The systolic array utilizes a top-to-bottom serial bias injection and a top-to-bottom result draining daisy chain. This results in the following temporal exit order:
1. **Cycle 0:** Row 15 (Bottom Row)
2. **Cycle 1:** Row 14
3. ...
4. **Cycle 15:** Row 0 (Top Row)

The AGU implements a **Decremental Counter** (`current_addr`).
- Upon `start_pulse_i`, it initializes to `4'd15`.
- Every time a `final_valid_i` is detected (indicating a deskewed row is ready), it decrements the address.
- This maps the Bottom Row to Address 15 and the Top Row to Address 0, restoring standard spatial orientation.

## Termination Logic
The module uses a `row_cnt` to track progress. It only asserts `agu_buf_done_o` when the 16th row has been successfully committed. This acts as a hardware synchronization barrier, ensuring the L2 cluster is fully populated before the CSU triggers a Pooling or DMA task.

- - -
# Pooling Unit Architecture

The Pooling Unit implements a dynamic 2x2 spatial reduction engine using a "Line-Buffer" architecture.

## 1. Dual-Stage Reduction
- **Horizontal Stage:** Performs a 1x2 reduction (Max or Avg) on the 16-pixel input vector from the OFMap buffer, resulting in an 8-pixel intermediate vector.
- **Vertical Stage:** Uses a 16x8 `line_buf` to store the results of even-numbered rows. When an odd-numbered row is processed, it is reduced vertically against the stored even row.

## 2. Dynamic Boundary Support
The unit is "Tile-Aware". By using `activate_row_i` and `activate_col_i`, the FSM and reduction logic can handle partial tiles at the edges of a feature map without requiring external zero-padding. Out-of-bounds pixels are automatically clamped to zero.

## 3. Average vs Max Logic
- **Max:** Uses a signed comparison to select the largest value in the 2x2 neighborhood.
- **Average:** Sums the pairs and performs an arithmetic shift. This is optimized for 8-bit fixed-point inference.

## 4. Pipeline Flow
The FSM traverses the 16 Output Channels (OC) of the OFMap buffer. Each channel corresponds to one "row" in the memory. The unit processes these sequentially, maintaining a throughput of one pooled vector every two input rows.

- - -
# External Write-Back AGU Architecture

## 1. Addressing Math
The AGU performs real-time DRAM address calculation:
$DRAM\_Addr = Base\_Start\_Addr + (Global\_Row\_Count \times Line\_Stride)$
This allows the hardware to store non-contiguous rows in system memory, facilitating complex tiling and padding strategies in software.

## 2. Finite State Machine (FSM)
- **ST_IDLE:** Monitors for `burst_req_i`.
- **ST_FETCH:** Active state. It manages two concurrent processes:
    - **Local Fetch:** Reading data from the internal 16x16 buffer.
    - **External Commit:** Handshaking with the system DMA to export the data.

## 3. Handshake and Pipeline Logic
The AGU handles the **SRAM Latency vs. DMA Ready** conflict:
- If `dma_ready_i` is LOW, the AGU stops incrementing `rd_addr_q` and de-asserts `buf_rd_en_o`.
- The `valid_q` register stores the state of the "in-flight" data word, ensuring that when the DMA becomes ready, the correct pending word is presented.

- - -
# CSU Register File Architecture

The Register File is designed to support **Decoupled Access-Execute (DAE)**, ensuring the host CPU can prepare the next task while the accelerator is busy with the current one.

## 1. Shadow Buffering Logic
The module contains two distinct layers of registers:
- **Pending Bank:** Transparent to the CPU. Software can read and write these at any time.
- **Active Bank:** Transparent to the Hardware. These registers are locked during execution to ensure the AGUs receive stable, unchanging control signals.

## 2. Bank Promotion (Atomic Swap)
The swap from Pending to Active occurs only when:
1. `update_pending_flag == 1` (Requested by CPU via Reg `0x00[8]`).
2. `hw_busy_i == 0` (Hardware has finished the previous task and is in IDLE).

This mechanism allows for seamless back-to-back task execution without requiring a global system reset between layers.

## 3. Real-Time Telemetry Mapping
The register file acts as a multiplexer for hardware feedback. By aliasing 16-bit hardware counters into the 32-bit CPU read path, the host can monitor the fine-grained progress of Input Channels (IC), Tiles, and Computations through standard register polling.

- - -
# CSU Main FSM Architecture

The FSM is designed using a Moore-style state machine to ensure glitch-free control outputs to the high-frequency compute core.

## State Definitions
1. **ST_IDLE:** Awaiting a `start_pulse_i` from software.
2. **ST_RELOAD:** Triggers a reset of L1 buffer pointers to the beginning of the tile.
3. **ST_WAIT_DATA:** Stalls the pipeline until Bias, Weight, and IFMap buffers contain at least one valid vector.
4. **ST_PRELOAD_PULSE:** Executes the serial injection of bias and weight values into the PE local registers (Weight Stationary setup).
5. **ST_COMPUTE:** The active systolic execution phase.
    - In **FC mode**, it runs for a fixed cycle count.
    - In **CONV mode**, it manages the sliding window logic and shift-register handshakes.
6. **ST_SWITCH:** Barrier state for Multi-IC (3D) convolutions. It stalls the FSM until the Weight/IFMap AGUs have loaded the next channel's data.
7. **ST_DRAIN:** Triggers the vertical result extraction daisy-chain.
8. **ST_WB:** Signals the Level-3 AGU to perform an external DMA write-back to DRAM.

## Systolic Timing Logic
The FSM handles two critical hardware constants:
- **PRELOAD_WAIT_NUM:** The number of cycles required to shift weights/biases through the vertical height of the array.
- **COMPUTE_DRAIN_NUM:** The number of cycles required to extract the accumulated results from the bottom of the array.

## Multi-IC Barrier Mechanism
To support 3D convolutions without host intervention, the FSM uses the `ST_SWITCH` state. It monitors the `agu_switch_ready_i` signal. This ensures that the next set of weights is present in L1 before the next partial-sum accumulation begins.

- - -
# CSU Architecture & Dataflow

The CSU operates on a **Shadow-Banked Configuration** and a **Three-Stage Egress Pipeline**.

## 1. The Configuration Plane
Software stages parameters into the `pending` bank of the `csu_regfile`. Upon a `START` command, the `csu_top` waits for the hardware to be idle, then atomically swaps these parameters into the `active` bank. This ensures that the AGUs and FSM see a consistent set of parameters throughout the entire execution of a tile.

## 2. The Egress (Write-Back) Pipeline
Results follow a 3-stage normalization and processing path:
1. **Normalization:** `csu_wb_agu_to_buf` takes deskewed data from the compute core and stores it in the L2 OFMap Buffer in correct spatial order (reversing the systolic drain sequence).
2. **Pooling (Optional):** If enabled, `csu_pooling_unit` reads from the OFMap buffer, performs 2x2 reduction, and buffers rows.
3. **DMA Export:** `csu_wb_agu_to_ext` calculates DRAM addresses (using line strides) and handshakes with the system DMA to move data to external memory.

## 3. Barrier Synchronization
The CSU manages multiple "Barriers":
- **L1 Data Barrier:** The FSM stalls in `ST_WAIT_DATA` until AGUs have filled L1.
- **IC Barrier:** For 3D convolutions, the FSM and AGUs synchronize at every Input Channel (IC) boundary to refresh weights/IFMaps.
- **DMA Barrier:** The CSU tracks `all_ext_done` to ensure the Egress pipeline has cleared before allowing a new configuration swap.
