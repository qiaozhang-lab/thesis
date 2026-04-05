# Hardware/Include/Architecture

- - -
# Table of Contents
- [Hardware/Include/Architecture](#hardwareincludearchitecture)
- [Table of Contents](#table-of-contents)
- [Architectural Constants Overview](#architectural-constants-overview)
  - [Data Representation](#data-representation)
  - [Processing Element (PE) Array](#processing-element-pe-array)
  - [Convolution Support](#convolution-support)
- [Computational Architecture](#computational-architecture)
  - [Matrix-to-Hardware Mapping](#matrix-to-hardware-mapping)
  - [Arithmetic Logic: Radix-4 Booth Encoding](#arithmetic-logic-radix-4-booth-encoding)
- [Memory System Architecture](#memory-system-architecture)
  - [Hierarchy Design](#hierarchy-design)
    - [L1 Memory (Local Scratchpad)](#l1-memory-local-scratchpad)
    - [L2 Memory (Global Buffer)](#l2-memory-global-buffer)
- [CSU Architecture \& Control Flow](#csu-architecture--control-flow)
  - [Register Map Philosophy](#register-map-philosophy)
  - [Ping-Pong Buffering](#ping-pong-buffering)

- - -
# Architectural Constants Overview

The constants defined in `def_basic.sv` dictate the throughput and scalability of the Systolic Array.

## Data Representation
The design adopts a hierarchical bit-width strategy:
- **WORD_W (32-bit):** Used for high-precision accumulation and system-bus interfacing.
- **HALFWORD_W (16-bit):** Typically the default precision for activation and weight values.
- **BYTE_W (8-bit):** Supported for future quantization-aware features.

## Processing Element (PE) Array
The Systolic Array is physically organized as a $16 \times 16$ grid.
- The dimension is dynamically tied to `HALFWORD_W`, ensuring that the array width matches the standard data processing lane width of the system.
- This $16 \times 16$ configuration provides 256 PEs, offering a balance between massive parallelism and manageable routing congestion.

## Convolution Support
The architecture is optimized for kernels up to $8 \times 8$.
- By using a 3-bit `KERNEL_WIDTH` for control registers, the hardware supports standard kernel sizes ($1\times1$, $3\times3$, $5\times5$, $7\times7$) with minimal overhead.

- - -
# Computational Architecture

The computation strategy of this accelerator is optimized for high-throughput matrix-vector multiplication, utilizing advanced arithmetic techniques.

## Matrix-to-Hardware Mapping
The architecture treats the Systolic Array as a logical matrix of size `MATRIX_H` by `MATRIX_W`.
- By default, these dimensions are 1:1 with the physical `SYSTOLIC_ARRAY` parameters.
- This abstraction allows the control logic to manage data tiles as sub-matrices, facilitating easier scaling of the computational workload.

## Arithmetic Logic: Radix-4 Booth Encoding
To achieve high-speed multiplication within each PE, the design employs Radix-4 Booth Encoding.
- **Radix-4 Advantage:** Reduces the number of partial products by half compared to standard multiplication, significantly lowering area and power consumption in the multiplier tree.
- **Encoding Scheme:** The `BoothCodeType_t` defines the five possible operations on the multiplicand:
    - `Times2`, `Times1`: Shift and add operations.
    - `Times0`: Zeroing logic.
    - `TimesNeg1`, `TimesNeg2`: Subtraction logic (2's complement inversion).

- - -
# Memory System Architecture

The accelerator utilizes a tiered memory hierarchy to balance hardware area, power consumption, and data reuse efficiency.

## Hierarchy Design

### L1 Memory (Local Scratchpad)
The L1 layer is tightly coupled with the Systolic Array to provide low-latency operand delivery.
- **IFMap L1:** Sized to `MAX_KERNEL_H` to support sliding window convolutions. The width accounts for parallel data access across the array width plus the kernel overlap (`BANK_NUM_W + MAX_KERNEL_W - 1`).
- **Weight L1:** Designed for **Weight Stationary** dataflow. It allows weights to be buffered locally, reducing the power-intensive fetches from L2 during the inner loops of the computation.
- **Bias L1:** Buffers bias values to be injected into the accumulation path at the output stage of the systolic array.

### L2 Memory (Global Buffer)
The L2 layer acts as the primary on-chip storage for tiled data.
- **Banking Strategy:** The L2 is heavily banked to match the throughput of the systolic array. By having the number of banks equal to the array dimensions (W/H), the system can perform vector reads/writes in a single clock cycle.
- **Double Buffering:** The depths are configured to allow for potential double-buffering schemes, enabling the overlapping of compute and data communication (DMA transfers).

- - -
# CSU Architecture & Control Flow

The CSU serves as the primary interface between the host processor (driver) and the systolic array datapath.

## Register Map Philosophy
The configuration is logically grouped into functional blocks:
1. **Execution Control (`gctrl`):** Bit-mapped flags for immediate hardware triggers and feature toggles (e.g., Systolic Skewing, Pooling).
2. **Task Hierarchy:** Parameters like `tile_num` and `ic_num` allow the hardware to autonomously iterate through large neural network layers without host intervention.
3. **Memory Virtualization:** By providing `ifmap_base`, `wgt_base`, and `bias_base`, the CSU decouples the physical SRAM banks from the logical data structures.
4. **DMA Engine Integration:** The "External Memory Write-Back" parameters directly drive the DMA controller to move finished results from the OFMap L2 back to System DRAM.

## Ping-Pong Buffering
The fields `ifmap_sel` and `ofmap_sel` facilitate double-buffering. While the Systolic Array processes one cluster of banks (e.g., Cluster 0), the DMA can load the next tile into Cluster 1, hiding memory latency.
