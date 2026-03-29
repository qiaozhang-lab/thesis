# Hardware/Compute/Interface

---
# Table  of Contents
- [Hardware/Compute/Interface](#hardwarecomputeinterface)
- [Table  of Contents](#table--of-contents)
- [Systolic PE Port Interface Details](#systolic-pe-port-interface-details)
  - [Processing Element (`conv_pe.sv`)](#processing-element-conv_pesv)
    - [Global \& Accumulator Interface](#global--accumulator-interface)
    - [Stream Interfaces (using SystemVerilog `stream_if`)](#stream-interfaces-using-systemverilog-stream_if)
  - [Multiplier (`multiplier.sv`)](#multiplier-multipliersv)
- [Heterogeneous PE Port Interface Details](#heterogeneous-pe-port-interface-details)
  - [1. Global \& Accumulator Interface](#1-global--accumulator-interface)
  - [2. Stream Interfaces](#2-stream-interfaces)
- [16x16 Heterogeneous Systolic Array Top Port Interface Details](#16x16-heterogeneous-systolic-array-top-port-interface-details)
  - [1. Global \& Mode Control](#1-global--mode-control)
  - [2. Serial Preload \& Drain Interface](#2-serial-preload--drain-interface)
  - [3. Edge Data Interfaces (Array Boundaries)](#3-edge-data-interfaces-array-boundaries)
- [De-skew FIFOs Port Interface Details](#de-skew-fifos-port-interface-details)
  - [1. Global Signals](#1-global-signals)
  - [2. Systolic Array Interface (Skewed Input)](#2-systolic-array-interface-skewed-input)
  - [3. Post-Processing Interface (Aligned Output)](#3-post-processing-interface-aligned-output)
- [Post-Processing \& Streaming Pooling Engine Port Interface Details](#post-processing--streaming-pooling-engine-port-interface-details)
  - [1. Post Processor (`post_process.sv`)](#1-post-processor-post_processsv)
  - [2. Streaming Pooling (`streaming_pool.sv`)](#2-streaming-pooling-streaming_poolsv)
- [Compute Subsystem Top Port Interface Details](#compute-subsystem-top-port-interface-details)
  - [1. Global \& Configuration Interface (CSR)](#1-global--configuration-interface-csr)
  - [2. Execution Triggers](#2-execution-triggers)
  - [3. L1 Data Streams (Input)](#3-l1-data-streams-input)
  - [4. L2 Data Streams (Output)](#4-l2-data-streams-output)

---
# Systolic PE Port Interface Details

## Processing Element (`conv_pe.sv`)

### Global & Accumulator Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | Clock and asynchronous active-low reset. |
| `preload_i` | IN | 1 | High to overwrite the accumulator with a Bias value. |
| `drain_en_i` | IN | 1 | High to shift the accumulator value down the column. |
| `drain_in_i` | IN | `ACC_W` | 32-bit data arriving from the North PE (or Bias Buffer). |
| `drain_out_o` | OUT| `ACC_W` | 32-bit data passing to the South PE (or Output Buffer). |

### Stream Interfaces (using SystemVerilog `stream_if`)
| Interface Name | Dir | Payload | Description |
| :--- | :--- | :--- | :--- |
| `din_west` | SLAVE | `INT_W` | Incoming data stream from the West. |
| `din_north`| SLAVE | `INT_W` | Incoming data stream from the North. |
| `dout_east`| MASTER| `INT_W` | Outgoing data stream to the East. |
| `dout_south`| MASTER| `INT_W` | Outgoing data stream to the South. |
*(Note: `stream_if` bundles `valid`, `ready`, and `data` signals.)*

## Multiplier (`multiplier.sv`)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `multiplier_i` | IN | `A_W` (8) | Signed 8-bit operand (Booth encoded). |
| `multiplicand_i` | IN | `B_W` (8) | Signed 8-bit operand. |
| `product_o` | OUT| `SUM_W` (16)| Signed 16-bit resulting product. |

---
# Heterogeneous PE Port Interface Details

## 1. Global & Accumulator Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | Clock and asynchronous active-low reset. |
| `fc_mode_i` | IN | 1 | `1` = FC Mode (Broadcast), `0` = CONV Mode (Systolic). |
| `broadcast_feature` | IN | `INT_W` | Shared global bus providing the IFMap for FC computation. |
| `preload_i` | IN | 1 | High to overwrite the accumulator with a Bias value. |
| `drain_en_i` | IN | 1 | High to shift the accumulator value down the column. |
| `drain_in_i` | IN | `ACC_W` | 32-bit data arriving from the North PE (or Bias Buffer). |
| `drain_out_o` | OUT| `ACC_W` | 32-bit data passing to the South PE (or Output Buffer). |

## 2. Stream Interfaces
| Interface Name | Dir | Payload | Description |
| :--- | :--- | :--- | :--- |
| `din_west` | SLAVE | `INT_W` | Incoming weight stream from the West L1 Buffer. |
| `din_north`| SLAVE | `INT_W` | Incoming IFMap stream from the North (Used in CONV mode). |
| `dout_east`| MASTER| `INT_W` | Outgoing weight stream to the East (Clamped in FC mode). |
| `dout_south`| MASTER| `INT_W` | Outgoing IFMap stream to the South (Clamped in FC mode). |

---
# 16x16 Heterogeneous Systolic Array Top Port Interface Details

## 1. Global & Mode Control
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | Master clock and async active-low reset. |
| `fc_mode_i` | IN | 1 | `1` = Enable FC broadcast mode & gate Col 1-15. |
| `broadcast_feature_i` | IN | `INT_W` | Shared IFMap bus for Column 0 during FC mode. |

## 2. Serial Preload & Drain Interface
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `preload_global_i` | IN | 1 | High to shift `bias_serial_i` into the accumulators. |
| `bias_serial_i` | IN | `ACC_W` | Incoming bias stream (broadcast to top of all columns). |
| `drain_en_i` | IN | `ARRAY_W`| Per-column enable to shift results down. |
| `drain_out_o`| OUT| `ARRAY_W * ACC_W`| 32-bit accumulated results exiting the bottom of the array. |

## 3. Edge Data Interfaces (Array Boundaries)
*All boundary interfaces contain `valid` (IN/OUT), `data` (IN/OUT), and `ready` (OUT/IN).*

| Interface Bundle | Edge | Payload | Description |
| :--- | :--- | :--- | :--- |
| `din_west_*` | Left Edge | `ARRAY_H * INT_W` | Weights entering the array from L1 Weight Buffer. |
| `din_north_*`| Top Edge | `ARRAY_W * INT_W` | IFMaps entering the array from L1 IFMap Buffer. |
| `dout_east_*`| Right Edge| `ARRAY_H * INT_W` | Weights exiting the array (can be left unconnected). |
| `dout_south_*`| Bottom Edge| `ARRAY_W * INT_W` | IFMaps exiting the array (can be left unconnected). |

---
# De-skew FIFOs Port Interface Details

## 1. Global Signals
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | Clock and asynchronous active-low reset. |

## 2. Systolic Array Interface (Skewed Input)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `din_valid_i` | IN | `ARRAY_W` | Array of valid signals, one for each staggered column. |
| `din_data_i`  | IN | `ARRAY_W * DATA_W` | Accumulated results emerging diagonally from the array bottom. |

## 3. Post-Processing Interface (Aligned Output)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dout_valid_o` | OUT| 1 | **Single global valid flag**. Asserts when the entire 16-word vector is fully aligned and ready. |
| `dout_data_o`  | OUT| `ARRAY_W * DATA_W` | Dense, flattened parallel vector ready for memory write-back. |

---
# Post-Processing & Streaming Pooling Engine Port Interface Details

## 1. Post Processor (`post_process.sv`)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `acc_raw_i` | IN | `ACC_WIDTH` | 32-bit input from De-skew FIFO. |
| `has_relu_i`| IN | 1 | Enable flag for ReLU activation. |
| `has_scale_i`|IN | 1 | Enable flag for Quantization Shift. |
| `shift_num_i`|IN | `INT_WIDTH` | Number of bits to arithmetic-right-shift. |
| `quant_o`   | OUT| `INT_WIDTH` | 8-bit quantized result. |

## 2. Streaming Pooling (`streaming_pool.sv`)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `pool_en_i` / `pool_type_i`| IN | 1 | Enable flag / Type (`0`=Max, `1`=Avg). |
| `valid_i` | IN | 1 | Input valid strobe from Post-Processor. |
| `data_i` | IN | `ARRAY_W * DATA_W`| Array of 16 quantized 8-bit values. |
| `valid_o` | OUT| 1 | Output valid strobe. |
| `data_o` | OUT| `ARRAY_W * DATA_W`| Array of output values. If pooled, only `[0:7]` contain valid data. |

---
# Compute Subsystem Top Port Interface Details

## 1. Global & Configuration Interface (CSR)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `clk_i` / `rst_async_n_i`| IN | 1 | Clock and asynchronous active-low reset. |
| `fc_mode_i` | IN | 1 | `1` = Enable FC Mode (Clock gates Cols 1-15). |
| `broadcast_feature_i` | IN | `INT_W` | Shared IFMap bus for Column 0 in FC mode. |
| `has_relu_i`| IN | 1 | Enable hardware ReLU. |
| `has_scale_i`| IN | 1 | Enable hardware Quantization (Right Shift). |
| `shift_num_i`| IN | `INT_W` | Number of bits to shift during quantization. |
| `pool_en_i` | IN | 1 | Enable 2x2 Streaming Pooling. |
| `pool_type_i`| IN | 1 | `0` = Max Pool, `1` = Avg Pool. |

## 2. Execution Triggers
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `preload_i` | IN | 1 | Single-cycle trigger to start the 16-cycle Bias FSM. |
| `bias_i` | IN | `16 * ACC_W` | Dense array of 16 biases from L1 Bias Buffer. |
| `drain_en_i`| IN | 1 | Single global trigger to start the staggered result drain. |

## 3. L1 Data Streams (Input)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `din_west_valid_i` | IN | `16` | Skewed Weight vectors input valid from L1 Weight Buffer. |
| `din_west_data_i*` | INT | `16 * INT_W` | Skewed Weight vectors input data from L1 Weight Buffer. |
| `din_west_ready_o*` | OUT | `16` |  `compute_top` has prepared ready to receive L1 Weight Buffer.|
| `din_north_valid_i`| IN | `16` | Skewed IFMap vectors input valid from L1 IFMap Buffer. |
| `din_north_data_i`| IN | `16 * INT_W` | Skewed IFMap vectors input data from L1 IFMap Buffer. |
| `din_north_*`| OUT | `16 * INT_W` | `compute_top` has prepared ready to receive L1 IFMap Buffer.|

## 4. L2 Data Streams (Output)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `final_valid_o` | OUT| 1 | Global valid strobe for the flattened, processed OFMap vector. |
| `final_data_o` | OUT| `16 * INT_W` | Final 8-bit OFMap ready for L2 SRAM writeback. |
