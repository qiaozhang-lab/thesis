# 🧠 Global Memory Subsystem & L2 Integration

## 📖 Overview
The Global Memory Subsystem is the data-delivery backbone of the Edge AI Accelerator. It gracefully decouples the high-latency, synchronous world of external DRAM (via AXI Master) from the ultra-strict, zero-bubble, skewed-timing world of the 16x16 Systolic Array.

By integrating the **L2 On-chip Buffer Subsystem** and the **L1 Spatiotemporal Skewing Subsystem**, this module acts as a robust shock-absorber. It guarantees that the compute arrays are fed continuously without stalls, maximizing MAC utilization to nearly 100%.

---

## 🏗️ Architecture Hierarchy

### 1. Global Memory Top (`memory_top.sv`)
The absolute top-level wrapper. It shields the compute subsystem from memory access complexities.
- **Interfaces**:
  - `[AXI Master Ports]`: Independent Read/Write channels for IFMap, OFMap, Weights, and Biases.
  - `[Compute Feed Ports]`: Diagonal wavefront output arrays (`ifmap_data_o`, `weight_data_o`).
  - `[Compute Writeback]`: Direct bypass port allowing the Streaming Pooling Engine (SPE) to write final OFMaps directly into L2 Memory for eventual spilling to DRAM.

### 2. L2 Memory Subsystem (`l2_memory_top.sv`)
The on-chip SRAM manager featuring intelligent Double-Buffering (Ping-Pong) and Hardware Address Generation Units (AGUs).
- **Dual-Buffering (Ping-Pong)**: Strictly isolates DMA writes from L1 reads. While the compute array consumes tile $T$, the DMA pre-fetches tile $T+1$.
- **Inter-layer Memory Swapping (`layer_swap_i`)**: Dynamically swaps the roles of IFMap and OFMap physical SRAM clusters between network layers, enabling entirely in-place depthwise progression without unnecessary DRAM round-trips.
- **3D Feature AGU**: Translates contiguous AXI burst reads into padded, tiled 3D bounding boxes (`req_h`, `req_w`, `req_c`), injecting standard spatial zero-padding natively at the hardware level.

---

## ⚡ Core Features & Latency Protocol

| Feature | Description | Latency / Timing |
| :--- | :--- | :--- |
| **Zero-bubble Emission** | L1 precisely schedules wavefronts based on 2D convolution sliding window rules. | No stall during tile execution. |
| **Synchronous SRAM Alignment** | Internal AGU pipelines delay read-valid signals by 1 cycle (`WAIT_L2_RD`). | 1 cycle (SRAM Read Latency). |
| **AXI Byte-Addressing** | DRAM pointers increment by exactly `DATA_W / 8` strictly adhering to AXI4 protocols. | Dynamic based on Burst length. |
| **Spill & Fill Overlap** | OFMap spilling to DRAM executes concurrently with Weight/IFMap fetching. | Completely hidden. |

---

## 🔌 Major Interfaces (`memory_top.sv`)

### Configuration (CSR)
| Port | Dir | Description |
|:---:|:---:|:---|
| `layer_swap_i` | In | `0`: Cluster X is IFMap, Y is OFMap. `1`: Y is IFMap, X is OFMap. |
| `*_ping_active_i` | In | Ping-Pong handover flags for isolated read/write access. |
| `spill_en_i` | In | Enables dirty OFMap eviction to external DRAM. |

### Compute-Side Handshake
| Port | Dir | Description |
|:---:|:---:|:---|
| `ifmap/weight_data_o` | Out | 16-lane spatiotemporally skewed wavefronts. |
| `l1_array_drain_en_o` | Out | Fired identically when the final PE completes its MAC. |
| `compute_ofmap_we_i` | In | Write-enable directly from the Array's Pooling Engine. |

*Generated for Edge AI Accelerator Thesis / Architect: Qiao Zhang*
