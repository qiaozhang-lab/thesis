# 🧠 计算子系统顶层 (Compute Subsystem Top - `compute_top.sv`)

## 📖 概述 (Overview)
`compute_top` 是本边缘人工智能（Edge AI）加速器的心脏。它实现了一个基于 **输出驻留（Output-Stationary, OS）** 数据流的端到端定制化算术数据通路。

该模块高度集成了 $16 \times 16$ 异构脉动阵列、一维向量化后处理单元（PPU Array）、去倾斜时空对齐电路（De-skew FIFOs）以及流式池化引擎（Streaming Pooling Engine）。本模块在硬件底层实现了从 `INT8 MAC计算` $\rightarrow$ `32-bit原位累加` $\rightarrow$ `瀑布级联排空` $\rightarrow$ `波前物理拍平` $\rightarrow$`8-bit量化激活` $\rightarrow$ `零开销池化` 的全自动流水线。

---

## ✨ 核心架构亮点 (Architectural Highlights)
1. **极致的物理布线收敛 (Extreme Routing Convergence)**：
   - **瀑布级联排空**：利用内部垂直移位链将排空数据总线数量从 8192 根骤降至 512 根。
   - **脉动偏置预载 (Systolic Bias Preloading)**：通过**复用垂直排空链**实现偏置注入，彻底消除了横跨阵列的 512 根（16通道 $\times$ 32位）全局偏置布线。这种“以时间换空间”的设计极大地缓解了后端布局布线（PR）的拥塞。
2. **多模态算子重构与动态门控 (Multi-mode & Clock Gating)**：支持 CONV（卷积）与 FC（全连接）模式的单周期热切换。在 FC 模式下，硬件自动切断非活跃列的时钟树，压榨动态功耗。
3. **阵列边缘后处理 (Edge-Vectorized PPU)**：将缩放（Scale）与 ReLU 逻辑部署在阵列底部。仅用 16 个 PPU 即可在排空阶段完成 256 个 PE 的实时量化。
4. **零周期开销流式池化 (Zero-overhead Streaming Pool)**：池化引擎紧跟去倾斜对齐电路，在数据流出阵列的同时完成 2x2 降采样。

---

## 🧱 内部微架构数据流 (Dataflow Pipeline)

```text
       [Weights]         [IFMaps]
           │                │
           ▼                ▼
┌──────────────────────────────────────┐
│        16x16 Systolic Array          │ (OS Dataflow)
│  (32-bit Psum securely sits in PEs)  │ ◀── [Serial Bias Preload Path]
└──────────────────────────────────────┘      (Reuses Drain Chain)
           │[32-bit Cascade Drain]
           ▼
┌──────────────────────────────────────┐
│     De-skew FIFOs (D_j = 15 - j)     │ (Spatiotemporal Alignment)
└──────────────────────────────────────┘
           │   [32-bit Flattened Vector]
           ▼
┌──────────────────────────────────────┐
│     1D Vector PPU Array (16 units)   │ (ReLU & Scale >> Shift)
└──────────────────────────────────────┘
           │[8-bit Skewed Wavefront]
           ▼
┌──────────────────────────────────────┐
│     Streaming Pooling Engine (SPE)   │ (2x2 Max/Avg, Operand Isolation)
└──────────────────────────────────────┘
           │[8-bit Final Output]
           ▼
        [To L2]
```

---

## 🔌 端口与接口规范 (Port Details)

### 1. 全局与控制信号
| 端口名 | 方向 | 位宽 | 描述 |
| :--- | :---: | :---: | :--- |
| `clk_i` | Input | 1 | 系统主时钟。 |
| `rst_async_n_i` | Input | 1 | 异步低电平有效复位信号。 |
| `preload_i` | Input | 1 | **预载触发脉冲**。拉高一拍启动内部状态机，开始为期 **16 周期** 的偏置串行注入过程。 |
| `bias_i` | Input | ARRAY_H * ACC_W | **偏置向量输入**。由 L1 发出的 16 个输出通道的 32-bit 偏置。 |

### 2. 计算与逻辑配置
| 端口名 | 方向 | 位宽 | 描述 |
| :--- | :---: | :---: | :--- |
| `fc_mode_i` | Input | 1 | `0`: 卷积模式；`1`: 全连接模式。 |
| `drain_en_i` | Input | 1 | **排空使能**。由顶层控制器拉高 **精确的 16 个周期** 以排出阵列结果。 |
| `shift_num_i`| Input | INT_W | **量化移位值**。算术右移的位数。 |
| `pool_en_i` | Input | 1 | `1`: 开启池化；`0`: 池化旁路。 |

---

## 🕹️ 典型执行工作流 (Standard Execution Workflow)

### Phase 1: 初始化配置 (Configuration Phase)
- 下发网络参数（`fc_mode_i`, `pool_en_i` 等）。

### Phase 2: 偏置脉动预载 (Systolic Bias Preload Phase)
1. 控制器产生一个 **1 拍的高电平脉冲** 至 `preload_i`。
2. `compute_top` 内部状态机捕获 `bias_i` 并启动移位链。
3. **[重要]**：控制器（L1 AGU）必须**等待 16 个时钟周期**。在此期间，16 个偏置值逐级下沉，直到每个 PE 的 `acc_val` 都完成初始化。

### Phase 3: 脉动计算 (Systolic Compute Phase)
1. L1 启动数据发射，阵列进入 MAC 累加状态。
2. 此阶段 `acc_val` 原地累加，无输出。

### Phase 4: 脉动排空 (Systolic Draining Phase)
1. 计算结束。控制器拉高 `drain_en_i` **精确的 16 个周期**。
2. 数据如瀑布般从阵列底部掉出，依次进入 PPU、去倾斜 FIFO 和池化引擎。

---

## 🛠️ 常见问题 (FAQ)

**Q: 为什么偏置注入从 1 拍变成了 16 拍？**
> A: 为了消除横穿 16 列 PE 的 512 根全局信号线。通过将偏置串行化并复用现有的垂直“瀑布排空链”，我们将布线资源消耗降低了近 95%，代价仅是启动前的 16 周期延迟，这在长序列计算中几乎可以忽略。

**Q: 在偏置预载（Preload）时，阵列顶部还可以输入 IFMap 吗？**
> A: **不可以**。由于预载占用了垂直数据通道，在预载的 16 周期内，必须停止向 `din_north` 输入任何有效特征图数据。

---
*Generated for Edge AI Accelerator Thesis / Architect: Qiao Zhang*
