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
- [16x16 Heterogeneous Systolic Array Top Specification](#16x16-heterogeneous-systolic-array-top-specification)
  - [1. Parameters](#1-parameters-2)
  - [2. Modes of Operation](#2-modes-of-operation)
  - [3. Preload and Drain Paradigm](#3-preload-and-drain-paradigm)
- [De-skew FIFOs Specification](#de-skew-fifos-specification)
  - [1. Parameters](#1-parameters-3)
  - [2. Mathematical Delay Model](#2-mathematical-delay-model)
- [Post-Processing \& Streaming Pooling Engine Specification](#post-processing--streaming-pooling-engine-specification)
  - [1. Parameters](#1-parameters-4)
  - [2. Operating Modes](#2-operating-modes-1)
    - [Post-Processor Modes](#post-processor-modes)
    - [Streaming Pooling Modes](#streaming-pooling-modes)
- [Compute Subsystem Top Specification](#compute-subsystem-top-specification)
  - [1. Parameters](#1-parameters-5)
  - [2. Integrated Processing Pipeline](#2-integrated-processing-pipeline)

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
# 16x16 Heterogeneous Systolic Array Top Specification

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `ARRAY_H` | 16 | Number of rows in the Systolic Array. |
| `ARRAY_W` | 16 | Number of columns in the Systolic Array. |
| `INT_W`   | 8  | Bit-width of operands (Activations/Weights). |
| `ACC_W`   | 32 | Bit-width of the Accumulator and Drain path. |

## 2. Modes of Operation
* **CONV Mode (`fc_mode_i = 0`)**: All 256 PEs are active. Data propagates West $\rightarrow$ East (Weights) and North $\rightarrow$ South (IFMaps) in a staggered 2D wavefront.
* **FC Mode (`fc_mode_i = 1`)**: Only the 16 PEs in Column 0 compute. They receive IFMaps globally via `broadcast_feature_i`. Columns 1–15 are clock-gated.

## 3. Preload and Drain Paradigm
The array utilizes a unified 32-bit vertical bus for both preloading and draining:
* **Preload Phase**: `bias_serial_i` provides a stream of 16 biases. As `preload_global_i` is held high, these biases shift down the array rows. Since `bias_serial_i` broadcasts to all columns simultaneously, Row $i$ across all columns will receive the exact same Bias $i$.
* **Drain Phase**: `drain_en_i` shifts the computed 32-bit MAC results downwards, eventually exiting the array at `drain_out_o`.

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

## 1. Parameters
| Parameter | Default Value | Description |
| :--- | :--- | :--- |
| `ARRAY_H` | 16 | Array Height (Number of rows / Input Channels). |
| `ARRAY_W` | 16 | Array Width (Number of columns / Output Channels). |
| `INT_W`   | 8  | Bit-width of input operands and final output features. |
| `ACC_W`   | 32 | Bit-width of the internal accumulators and biases. |

## 2. Integrated Processing Pipeline
A data beat entering the `compute_top` undergoes the following sequential transformations:
1. **Multiply-Accumulate (MAC)**: $W \times I + Bias$ (32-bit internal precision).
2. **ReLU Activation**: $\max(0, MAC)$ (Configurable via `has_relu_i`).
3. **Quantization (Scale)**: $ReLU\_Out \gg shift\_num\_i$ (Configurable via `has_scale_i`).
4. **De-skewing**: $15 - j$ cycle alignment (Realigns the diagonal output into a flat 1D vector).
5. **Streaming Pooling**: 2x2 Max or Average pooling across temporal rows (Configurable via `pool_en_i` and `pool_type_i`).
