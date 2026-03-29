# Hardware/CSU/README

---
# Table of Contents
- [Hardware/CSU/README](#hardwarecsureadme)
- [Table of Contents](#table-of-contents)
- [CSU Register Map](#csu-register-map)
  - [Group 0: 顶层控制与状态 (Global Control \& Status)](#group-0-顶层控制与状态-global-control--status)
  - [Group 1: 脉动阵列与计算配置 (Compute \& PPU Config)](#group-1-脉动阵列与计算配置-compute--ppu-config)
  - [Group 2: 操作数隔离掩码 (Operand Isolation Masks)](#group-2-操作数隔离掩码-operand-isolation-masks)
  - [Group 3: L2 AGU 搬运指令 (Fetcher Configs)](#group-3-l2-agu-搬运指令-fetcher-configs)

---
# CSU Register Map
## Group 0: 顶层控制与状态 (Global Control & Status)
| 偏移地址 | 寄存器名称 | 位宽 | 读写 | 功能描述 |
| :--- | :--- | :--- | :--- | :--- |
| `0x00` | `CSU_START` | 1 | W | **执行触发**：写 1 时，CSU 将影子寄存器同步为工作寄存器，并启动状态机执行。 |
| `0x04` | `CSU_STATUS`| 4 | R | **状态查询**：`[0]` Busy, `[1]` Computing, `[2]` Draining, `[3]` Wait Write-Back. |
| `0x08` | `OP_MODE` | 2 | R/W | **操作模式**：`[0]` `fc_mode_i` (0=CONV, 1=FC), `[1]` `skew_en_i` (时空波前倾斜使能)。 |

## Group 1: 脉动阵列与计算配置 (Compute & PPU Config)
| 偏移地址 | 寄存器名称 | 位宽 | 读写 | 功能描述 |
| :--- | :--- | :--- | :--- | :--- |
| `0x10` | `PPU_CFG` | 4 | R/W | `[0]` `has_relu_i`, `[1]` `has_scale_i`, `[2]` `pool_en_i`, `[3]` `pool_type_i` (0=Max, 1=Avg)。 |
| `0x14` | `PPU_SHIFT` | 8 | R/W | `shift_num_i` 量化右移位数。 |
| `0x18` | `KERNEL_DIM`| 8 | R/W | `[3:0]` `kernel_w_i`, `[7:4]` `kernel_h_i` (直接送给 IFMAP Buffer 的滑窗控制)。 |
| `0x1C` | `CHAN_CFG` | 1 | R/W | `is_multi_input_channels` (告知 IFMAP Buffer 换通道策略)。 |
| `0x20` | `POP_LIMIT` | 32 | R/W | **关键：本 Tile 需要向 Compute 吐出多少拍数据（Pop 次数）？** 到达此值后，CSU 停止计算并进入 Drain 阶段。 |

## Group 2: 操作数隔离掩码 (Operand Isolation Masks)
| 偏移地址 | 寄存器名称 | 位宽 | 读写 | 功能描述 |
| :--- | :--- | :--- | :--- | :--- |
| `0x30` | `MASK_IFMAP`| 16 | R/W | `l1_ifmap_mask_i`：强制锁死无效列的翻转。 |
| `0x34` | `MASK_WEIGHT`| 16 | R/W | `l1_weight_mask_i`：强制锁死无效行的翻转。 |
| `0x38` | `MASK_BIAS` | 16 | R/W | `preload_mask_i`：Bias 注入掩码。 |

## Group 3: L2 AGU 搬运指令 (Fetcher Configs)
| 偏移地址 | 寄存器名称 | 位宽 | 读写 | 功能描述 |
| :--- | :--- | :--- | :--- | :--- |
| `0x40` | `AGU_L2_W_BASE`| 32 | R/W | 本 Tile Weight 在 L2 SRAM 中的起始地址。 |
| `0x44` | `AGU_L2_W_SIZE`| 32 | R/W | 本 Tile 需要从 L2 搬运多少个 Word 的 Weight。 |
| `0x48` | `AGU_L2_I_BASE`| 32 | R/W | 本 Tile IFMAP 在 L2 SRAM 的起始地址。 |
| `0x4C` | `AGU_L2_I_SIZE`| 32 | R/W | 本 Tile 需要从 L2 搬运多少个 Word 的 IFMAP (含 Padding)。 |
| `0x50` | `AGU_L2_B_BASE`| 32 | R/W | 本 Tile Bias 在 L2 SRAM 的起始地址。 |
| `0x54` | `AGU_L2_OUT_BASE`| 32 | R/W | Psum 写回 L2 的目标基地址。 |

---
