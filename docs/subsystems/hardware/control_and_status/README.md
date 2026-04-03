# Hardware/CSU/README

---
# Table of Contents
- [Hardware/CSU/README](#hardwarecsureadme)
- [Table of Contents](#table-of-contents)
- [CSU Register Map(v1.1)](#csu-register-mapv11)
  - [1. 全局配置与状态 (Global \& Status)](#1-全局配置与状态-global--status)
  - [2. 任务限制与计数 (Task Limits \& Counters)](#2-任务限制与计数-task-limits--counters)
  - [3. 内存与搬运策略 (Memory Strategy)](#3-内存与搬运策略-memory-strategy)
  - [4. 搬运工地址 (AGU Addresses - 编译器预算)](#4-搬运工地址-agu-addresses---编译器预算)
  - [5. 执行参数 (Compute Params)](#5-执行参数-compute-params)

---
# CSU Register Map(v1.1)
我们将寄存器分为 **“配置组（Static Config）”**、**“任务限制组（Task Limits）”**、**“运行时状态组（Dynamic Status）”** 以及 **“存储策略组（Memory Strategy）”**。

## 1. 全局配置与状态 (Global & Status)
| 地址偏移 | 名称 | 位域 (Bits) | 属性 | 描述 |
| :--- | :--- | :--- | :--- | :--- |
| **0x00** | **`GCTRL`** | [0] | RW | **START**: 写 1 启动计算。 |
| | | [1] | RW | **MODE**: 0: CONV; 1: FC。 |
| | | [2] | RW | **SKEW_EN**: 1: 开启脉动阵列斜角对齐；0: 直通（FC 模式用）。 |
| | | [3] | RW | **IS_MULTI_IC**: 1: 开启 SWITCH 多通道循环；0: 单通道。 |
| | | [4] | RW | **POOL_EN**: 1: 开启池化模块 (固定 2x2 步长 2)。 |
| | | [6:5] | RW | **POOL_TYPE**: 00: Max Pool; 01: Avg Pool. |
| | | [7] | RW | **WB_EXT_EN**: 写回目标 -> 1: 片外 DRAM; 0: 片上 SRAM IO-Map。 |
| | | [8] | **W1S** | **UPDATE_PENDING**: 写 1 触发影子寄存器生效。告诉硬件：“下一套配置已就绪，当前跑完可无缝切换”。（硬件吃进配置后自动清零） |
| **0x04** | **`STATUS`** | [0] | RO | **BUSY**: 1: 硬件正在执行计算任务。 |
| | | [1] | **W1C** | **TILE_DONE_IRQ**: 当前 Tile 完成中断。（写 1 清零） |
| | | [2] | **W1C** | **LAYER_DONE_IRQ**: 整个大任务/层完成中断。（写 1 清零） |

## 2. 任务限制与计数 (Task Limits & Counters)
| 地址偏移 | 名称 | 位域 (Bits) | 描述 |
| :--- | :--- | :--- | :--- |
| **0x08** | **`TILE_CFG`** | [15:0] | **TILE_NUM**: 总共需要执行的 Tile 个数。 |
| | | [31:16]| **TILE_CNT**: (RO) 当前正在执行的 Tile 编号。 |
| **0x0C** | **`IC_CFG`** | [15:0] | **IC_NUM**: 总输入通道数（用于 SWITCH 循环判定）。 |
| | | [31:16]| **IC_CNT**: (RO) 当前正在计算的输入通道编号。 |
| **0x10** | **`ROW_MASK`** | [15:0] | **ROW_VAL_MASK**: 16-bit 掩码。若 `ROW_MASK[15]=0`，则阵列第 15 行对应的 Weight FIFO 不进行 Pop。 |

## 3. 内存与搬运策略 (Memory Strategy)

| 地址偏移 | 名称 | 位域 (Bits) | 描述 |
| :--- | :--- | :--- | :--- |
| **0x14** | **`SRAM_BANK_CFG`** | [1:0] | **IFMAP_SEL**: 0:A, 1:B, 2:C。 (当前计算读哪个) |
| | | [3:2] | **OFMAP_SEL**: 0:A, 1:B, 2:C。 (当前计算写哪个) |
| | | [5:4] | **DMA_SEL**: 0:A, 1:B, 2:C。 (DMA 正在搬哪个备份) |
| **0x18** | **`EXT_MEM_ADDR`** | [31:0] | **DRAM_OFFSET**: 当 `WB_EXT_EN=1` 时，数据从 SRAM 溢出到外部 DRAM 的起始地址。 |
| **0x1C** | **`SRAM_SIZE_CFG`** | [31:0] | **PIXEL_TOTAL**: 编译器计算好的当前 Tile 或当前层的总像素/数据量（用于 DMA 判断搬运结束）。 |

## 4. 搬运工地址 (AGU Addresses - 编译器预算)
| 地址偏移 | 名称 | 位域 (Bits) | 描述 |
| :--- | :--- | :--- | :--- |
| **0x20** | **`IFMAP_BASE`** | [31:0] | L2 内部偏移地址（或片外地址，取决于 `WB_EXT_EN`）。 |
| **0x24** | **`WGT_BASE`** | [31:0] | 权重基地址。 |
| **0x28** | **`BIAS_BASE`** | [31:0] | 偏置基地址（已预格式化）。 |
| **0x2C** | **`STRIDE_CFG2`** | [15:0] | **IFMAP_ROW_STRIDE**: 原图行跨度（Width）。 |
| | | [31:16]| **IFMAP_IC_STRIDE**: 通道间跨度（Height * Width）。 |


## 5. 执行参数 (Compute Params)
| 地址偏移 | 名称 | 位域 (Bits) | 描述 |
| :--- | :--- | :--- | :--- |
| **0x30** | **`CONV_GEOM`** | [7:0] | K_W |
| | | [15:8] | K_H |
| **0x34** | **`FC_GEOM`** | [31:0] | FC_LEN (全连接层拍数) |
| **0x38** | **`COL_MASK`** | [15:0] | **COL_VAL_MASK**: 关闭无效列（本次Tile OFMap 宽度小于 16 时使用）。 |
|          | **`BIAS_MASK`** | [31:16] | **BIAS_FETCH_MASK**: 关闭无效列的 Bias 注入（本次Tile OFMap 宽度小于 16 时使用）。用于 L1 bias buffer 的 `l2_bias_we_i` |
| **0x3C** | **`WIN_FETCH_LEN`** | [15:0] | 单通道搬运长度。<br>CONV = $K_W \times K_H$; FC = $FC\_LEN$ |

---

