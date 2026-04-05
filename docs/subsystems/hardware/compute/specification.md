# Hardware/Compute/Specification

---
# Table of Contents
- [Hardware/Compute/Specification](#hardwarecomputespecification)
- [Table of Contents](#table-of-contents)
- [Systolic PE Specification](#systolic-pe-specification)
  - [1. Parameters](#1-parameters)
  - [2. Operational Behaviors](#2-operational-behaviors)
  - [3. Multiplier Sub-Modules](#3-multiplier-sub-modules)
- [Heterogeneous PE Specification](#heterogeneous-pe-specification)
  - [1. Parameters](#1-parameters-1)
  - [2. Operating Modes](#2-operating-modes)
- [Hardware Specification: `systolic_top.sv`](#hardware-specification-systolic_topsv)
  - [1. Parameters](#1-parameters-2)
  - [2. Control Signals](#2-control-signals)
  - [3. Physical Boundaries](#3-physical-boundaries)
- [De-skew FIFOs Specification](#de-skew-fifos-specification)
  - [1. Parameters](#1-parameters-3)
  - [2. Mathematical Delay Model](#2-mathematical-delay-model)
- [Post-Processing \& Streaming Pooling Engine Specification](#post-processing--streaming-pooling-engine-specification)
  - [1. Parameters](#1-parameters-4)
  - [2. Operating Modes](#2-operating-modes-1)
    - [Post-Processor Modes](#post-processor-modes)
    - [Streaming Pooling Modes](#streaming-pooling-modes)
- [Compute Subsystem Top Specification](#compute-subsystem-top-specification)
  - [1. Computational Throughput](#1-computational-throughput)
  - [2. Latency Breakdown](#2-latency-breakdown)
  - [3. Power Management](#3-power-management)

---
# Systolic PE Specification

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `INT_W` / `A_W` / `B_W`| 8 | Bit-width of the incoming operands (Activations/Weights). |
| `ACC_W` | 32 | Bit-width of the local Accumulator and Drain/Preload datapath. |
| `SUM_W` | 16 | Bit-width of the multiplier product (`INT_W` * 2). |

## 2. Operational Behaviors
* **MAC Firing Condition**: A multiply-accumulate operation strictly occurs when `din_west.valid && din_north.valid && dout_east.ready && dout_south.ready` is true.
* **Preload / Drain Priority**: If `preload_i` or `drain_en_i` is asserted, the accumulator register directly latches `drain_in_i`. This *overrides* any MAC operation attempting to write to the accumulator.

## 3. Multiplier Sub-Modules
* `booth_encoder.sv`: Radix-4 Booth encoding (reduces partial products by half).
* `wallace_tree.sv`: Fast partial product reduction using Carry-Save Adders (CSA).
* `cla16.sv` (with `cla4.sv`): 16-bit Carry-Lookahead Adder for high-speed final addition.

---
# Heterogeneous PE Specification

## 1. Parameters
*(Inherited from `def_compute.sv`)*
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `INT_W` | 8 | Bit-width of the incoming operands (Activations/Weights). |
| `ACC_W` | 32 | Bit-width of the local Accumulator and Drain/Preload datapath. |

## 2. Operating Modes
* **CONV Mode (`fc_mode_i = 0`)**:
  * Multiplies `din_west.data` (Weight) with `din_north.data` (IFMap).
  * Enforces strict 4-way `valid`/`ready` handshaking.
  * Forwards data East and South.
* **FC Mode (`fc_mode_i = 1`)**:
  * Multiplies `din_west.data` (Weight) with `broadcast_feature` (IFMap).
  * Ignores `din_north.valid` and forces `din_north.ready = 0`.
  * Ignores downstream `dout_east.ready` and `dout_south.ready` to prevent stalls.
  * Forces `dout_east.valid = 0` and `dout_south.valid = 0` to isolate operands.

---
# Hardware Specification: `systolic_top.sv`

## 1. Parameters
| Parameter | Default | Description |
| :--- | :--- | :--- |
| `ARRAY_H` | 16 | Vertical dimension (Number of rows). |
| `ARRAY_W` | 16 | Horizontal dimension (Number of columns). |
| `INT_W` | 8 | Input bit-width (IFMap/Weights). |
| `ACC_W` | 32 | Internal accumulator and draining bit-width. |

## 2. Control Signals
- `fc_mode_i`: High enables FC features in Col 0 and gates Clocks for Col 1-15.
- `preload_global_i`: Global trigger to load weights into the PE internal registers.
- `drain_en_i[15:0]`: Per-column enable signal to initiate result extraction.

## 3. Physical Boundaries
- **West (Input):** `din_west_data_i[16]` - 8-bit inputs with valid/ready handshaking.
- **North (Input):** `din_north_data_i[16]` - 8-bit weight inputs.
- **South/East (Pass-through):** Boundary signals for array cascading or debugging.
- **Drain Out:** `drain_out_o[16]` - 32-bit accumulated results.

---
# De-skew FIFOs Specification

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `ARRAY_W` | 16 | Number of columns in the Systolic Array ($N$). |
| `DATA_W`  | 32 | Bit-width of the accumulated output data (e.g., INT32). |

## 2. Mathematical Delay Model
To align the diagonal wavefront, the module applies a statically calculated delay to each column $j$ (where $0 \le j < N$):
* **Delay Equation**: $D_j = N - 1 - j$
* **Column 0**: Arrives earliest, so it receives the maximum delay ($16 - 1 - 0 = 15$ cycles).
* **Column 15**: Arrives latest, so it receives the minimum delay ($16 - 1 - 15 = 0$ cycles).

By the time Column 15 outputs its data, Column 0's data has finished traversing its 15-cycle shift register, allowing both to emerge on the exact same clock edge.

---
# Post-Processing & Streaming Pooling Engine Specification

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `ARRAY_W` | 16 | Number of parallel data lanes (Output columns). |
| `ACC_WIDTH` | 32 | Bit-width of the raw accumulated MAC result. |
| `INT_WIDTH`/`DATA_W`| 8 | Bit-width of the quantized/pooled output feature. |

## 2. Operating Modes

### Post-Processor Modes
Controlled via per-layer Configuration Registers (CSR):
* **ReLU (`has_relu_i`)**: If `1`, negative 32-bit values are clamped to `0`. If `0`, values pass through unchanged.
* **Scale/Quantize (`has_scale_i`)**: If `1`, applies an arithmetic right shift (`shift_num_i`) to map the 32-bit accumulator back to an 8-bit range.

### Streaming Pooling Modes
* **Bypass (`pool_en_i = 0`)**: Data passes through identically. 16 inputs yield 16 outputs every valid cycle.
* **2x2 Max Pooling (`pool_en_i = 1`, `pool_type_i = 0`)**: Takes the maximum value of a 2x2 spatial window.
* **2x2 Avg Pooling (`pool_en_i = 1`, `pool_type_i = 1`)**: Takes the arithmetic mean of a 2x2 spatial window.
* **Throughput**: In pooling mode, two consecutive 16-wide input rows (32 pixels) are compressed into a single 8-wide output row (8 pixels). The `valid_o` signal asserts only once every two input cycles.

---
# Compute Subsystem Top Specification

## 1. Computational Throughput
- **Peak Performance:** 256 Multiply-Accumulates (MACs) per cycle @ 1GHz.
- **Precision:** 8-bit Signed Multiplication / 32-bit Accumulation.
- **Output:** 16 processed 8-bit values per cycle (synchronized).

## 2. Latency Breakdown
| Phase | Cycles | Description |
| :--- | :--- | :--- |
| **Preload** | 16 | Serial bias loading. |
| **Compute** | Variable | Depends on Tiling/Matrix size. |
| **Drain** | 16 | Vertical shift-out from array. |
| **Deskew** | 16 | Alignment in the output FIFOs. |

## 3. Power Management
- Utilizes the internal clock gating of `systolic_top`.
- PPU logic is gated by the valid signal from the drain path to minimize switching activity in the multipliers/shifters when idle.
