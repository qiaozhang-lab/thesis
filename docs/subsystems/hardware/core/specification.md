# Hardware/Core/Specification

- - -
# Table of Contents
- [Hardware/Core/Specification](#hardwarecorespecification)
- [Table of Contents](#table-of-contents)
- [Hardware Specification: `core_top.sv`](#hardware-specification-core_topsv)
  - [1. Physical Dimensions](#1-physical-dimensions)
  - [2. Arithmetic Capability](#2-arithmetic-capability)
  - [3. Supported Operations](#3-supported-operations)
  - [4. Latencies](#4-latencies)

- - -
# Hardware Specification: `core_top.sv`

## 1. Physical Dimensions
- **Array Size:** 16x16 Processing Elements (256 Total).
- **L2 Storage:** ~80KB Total on-chip SRAM (IFMap, Weight, Bias, OFMap).
- **L1 Storage:** Distributed Register-FIFOs and Skew lines.

## 2. Arithmetic Capability
- **Precision:** 8-bit Integer (INT8).
- **Accumulation:** 32-bit Integer (INT32).
- **Throughput:** 256 MACs/cycle.
- **Max Frequency:** 1.2 GHz (Target).

## 3. Supported Operations
- **Convolution:** 2D/3D (Standard, Padded, Tiled).
- **Fully Connected:** Vector-Matrix multiplication.
- **Pooling:** 2x2 Max/Average spatial reduction.
- **Activation:** ReLU.
- **Quantization:** Fixed-point scaling (Arithmetic shift).

## 4. Latencies
- **Register Read:** 0 cycles.
- **L2-to-L1 Data Setup:** 2 cycles.
- **Systolic Ramp-up:** 15 cycles.
- **Vertical Drain:** 16 cycles.
