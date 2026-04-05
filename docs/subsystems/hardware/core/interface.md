# Hardware/Core/Interface

- - -
# Tables of Contents
- [Hardware/Core/Interface](#hardwarecoreinterface)
- [Tables of Contents](#tables-of-contents)
- [Core Top-Level Port Interface Details](#core-top-level-port-interface-details)
  - [1. CPU Configuration Bus (CSR)](#1-cpu-configuration-bus-csr)
  - [2. DMA Ingress Bus (L2 Filling)](#2-dma-ingress-bus-l2-filling)
  - [3. DMA Egress Bus (DRAM Write-back)](#3-dma-egress-bus-dram-write-back)
  - [4. Global Configuration \& Status](#4-global-configuration--status)

- - -
# Core Top-Level Port Interface Details

## 1. CPU Configuration Bus (CSR)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `cpu_we_i` | IN | 1 | Write Enable. |
| `cpu_addr_i` | IN | 7 | 7-bit Register address. |
| `cpu_wdata_i` | IN | 32 | Write data. |
| `cpu_rdata_o` | OUT | 32 | Read data (Telemetry/Status). |

## 2. DMA Ingress Bus (L2 Filling)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_ifmap_en_i` | IN | 1 | IFMap L2 Write Enable. |
| `dma_ifmap_data_i`| IN | 8 [23] | 23-byte vectorized IFMap input. |
| `dma_wgt_en_i` | IN | 1 | Weight L2 Write Enable. |
| `dma_wgt_data_i` | IN | 8 [16] | 16-byte vectorized Weight input. |
| `dma_bias_en_i` | IN | 1 | Bias L2 Write Enable (Scalar). |
| `dma_bias_data_i` | IN | 32 | 32-bit scalar Bias input. |

## 3. DMA Egress Bus (DRAM Write-back)
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `dma_ext_ready_i` | IN | 1 | Ready from System DMA. |
| `dma_ext_valid_o` | OUT | 1 | Valid to System DMA. |
| `dma_ext_addr_o` | OUT | 32 | Target DRAM address. |
| `dma_ext_wdata_o` | OUT | 8 [16] | 16-pixel (or 8-pixel pooled) result vector. |

## 4. Global Configuration & Status
| Port Name | Dir | Width | Description |
| :--- | :--- | :--- | :--- |
| `has_relu_i` | IN | 1 | Hardware-level ReLU enable. |
| `has_scale_i` | IN | 1 | Hardware-level Quantization enable. |
| `irq_o` | OUT | 1 | Interrupt (Tile/Layer Done). |
