# 🚀 项目接手摘要：面向边缘计算的 CNN 加速器 (DAE-Backtracking 架构)

这是一个基于 **DAE（解耦访问执行）** 架构的高性能 CNN 边缘推理加速器，目标是实现真实全闭环的 `CONV1 -> CONV2 (包含池化) -> FC1` 推理过程。

#### 1. 核心架构与设计哲学 (已固化)
*   **Compute 核心：** 16x16 脉动阵列 (Systolic Array)。具备 FC 专属模式（旁路对齐，仅 Col 0 激活），数据计算完成后通过垂直链排出，经过 PPU (ReLU + 右移量化) 和 Deskew FIFO 恢复平面对齐。
*   **Memory 存储：** 分为 L2 (Centralized Buffer) 与 L1 (Array-Private Buffer)。采用 Ping-Pong 双缓冲设计掩盖延迟，包含 IFMap, Weight, Bias 和 OFMap 四个维度的独立 SRAM。
*   **CSU 控制中枢：**
    *   基于影子寄存器 (Shadow Bank) 的预取架构，支持硬件在后台进行数据搬运。
    *   拥有四大 AGU (IFMap, Weight, Bias, WB_EXT) 与 L1 FSM (`csu_l1_sync_ctrl`)，通过握手信号协调脉动阵列和 L2 存储。

#### 2. 关键硬件逻辑修正 (已合入)
在此前的 Debug 中，我们已经解决了大量深水区 Bug，数据通路已经可以跑通：
1.  **启动死锁与变量污染：** 修复了 TB 中 `cfg.gctrl` 的启动位写入，以及 SV `static` 任务中变量行内初始化的内存污染陷阱。
2.  **L1/L2 SRAM 交互时序：** 修复了 L1 FIFO full 信号反馈延迟导致的 L2 数据漏采（IFMap 滑动窗口回溯机制对齐）。
3.  **计算逻辑对齐：** 完美校准了 FC1 模式下的串行 Bias 注入顺序，以及 Python Golden Model 的 PPU (加偏置 -> ReLU -> 量化右移截断) 对齐。
4.  **幽灵导出 (Phantom Export) 定位：** 发现了 CONV2 开启池化时，`csu_wb_agu_to_ext` 被错误地多次触发（幽灵脉冲），导致 TB 的监控数组被垃圾数据提早填满，以及旧版 DMA 导出在 `Address = 0` 处多停留一拍的严重 Bug。

#### 3. 当前重大技术矛盾 (待解决)
为了解决“幽灵导出”和“0地址重复读取”问题，我们刚刚重写了 `csu_wb_agu_to_ext.sv`（DMA 导出模块），为其引入了 `task_start_i`（全局清零）、`burst_req_i`（导出触发）和 5-bit 防溢出计数器。
**👉 最新灾难现象：**
*   **波形特征：** 在 FC1 阶段（无池化模式），`pool_dma_rd_en_i`（连接到 `buf_rd_en_o`）**一次都没有被拉高过**。
*   **结果：** DMA 导出操作彻底罢工，TB 导出的 `tb_fc1_ofmap.hex` 文件内部全部变为 `x`（未知态）。
*   **初步嫌疑：** 新引入的 `task_start_i` (映射为 `start_pulse`) 和 `burst_req_i` (映射为 `ext_start`) 在 FC1 的启动瞬间可能发生了**时序碰撞**，导致 FSM 一直卡在 `IDLE`，或者局部指针被错误地反复清零。

#### 4. 下一步行动计划 (新窗口立即执行)
在新窗口中，我将上传：
1.  重写后的 `csu_wb_agu_to_ext.sv` 代码。
2.  `csu_top.sv` 中与其相连的连线逻辑（特别是 `ext_start` 和 `start_pulse` 的生成机制）。
3.  引发 Bug 时的 Verdi 波形详细时序（包括 `start_pulse_i`, `burst_req_i`, `state_q` 等信号的状态）。

---

你需要仔细阅读以下的代码内容，理清楚整个流程，然后找到藏在里面的 bug。

# Table of contents
- [🚀 项目接手摘要：面向边缘计算的 CNN 加速器 (DAE-Backtracking 架构)](#-项目接手摘要面向边缘计算的-cnn-加速器-dae-backtracking-架构)
      - [1. 核心架构与设计哲学 (已固化)](#1-核心架构与设计哲学-已固化)
      - [2. 关键硬件逻辑修正 (已合入)](#2-关键硬件逻辑修正-已合入)
      - [3. 当前重大技术矛盾 (待解决)](#3-当前重大技术矛盾-待解决)
      - [4. 下一步行动计划 (新窗口立即执行)](#4-下一步行动计划-新窗口立即执行)
- [Table of contents](#table-of-contents)
- [RTL Source Code](#rtl-source-code)
  - [TB](#tb)
  - [Core](#core)
  - [Compute](#compute)
  - [Memory](#memory)
    - [Memory Top](#memory-top)
    - [L1 Memory](#l1-memory)
      - [l1memory\_bias\_buffer.sv](#l1memory_bias_buffersv)
      - [l1memory\_ifmap\_buffer](#l1memory_ifmap_buffer)
      - [l1memory\_weight\_buffer.sv](#l1memory_weight_buffersv)
    - [L2 Memory](#l2-memory)
      - [l2memory\_bias\_buffer.sv](#l2memory_bias_buffersv)
      - [l2memory\_ifmap\_buffer.sv](#l2memory_ifmap_buffersv)
      - [l2memory\_ofmap\_buffer.sv](#l2memory_ofmap_buffersv)
      - [l2memory\_weight\_buffer.sv](#l2memory_weight_buffersv)
  - [CSU](#csu)
    - [CSU TOP](#csu-top)
    - [agu\_l2](#agu_l2)
      - [csu\_agu\_bias.sv](#csu_agu_biassv)
      - [csu\_agu\_ifmap.sv](#csu_agu_ifmapsv)
      - [csu\_agu\_weight.sv](#csu_agu_weightsv)
    - [agu\_wb](#agu_wb)
      - [csu\_wb\_agu\_to\_buf.sv](#csu_wb_agu_to_bufsv)
      - [csu\_pooling\_unit.sv](#csu_pooling_unitsv)
      - [csu\_wb\_agu\_to\_ext.sv](#csu_wb_agu_to_extsv)
    - [ctrl](#ctrl)
      - [csu\_l1\_sync\_ctrl.sv](#csu_l1_sync_ctrlsv)
      - [csu\_regfile.sv](#csu_regfilesv)
  - [Include](#include)
    - [def\_basic.sv](#def_basicsv)
    - [def\_memory.sv](#def_memorysv)
    - [def\_csu.sv](#def_csusv)
- [Model and Scripts](#model-and-scripts)
  - [LeNet5](#lenet5)
  - [Scripts](#scripts)
    - [export\_conv1.py](#export_conv1py)
    - [export\_conv2.py](#export_conv2py)
    - [export\_fc.py](#export_fcpy)
    - [BUG](#bug)

# RTL Source Code

## TB
```systemverilog

/**
 * @Author: Qiao Zhang
 * @Description: Seamless NPU Top Testbench - Final Hardened Edition
 *               - 修复 Automatic Variable 报错。
 *               - 对齐 FC 模式下脉动阵列第一列 (Col 0) 垂直排液的硬件行为。
 *               - 完美导出 120 维 FC1 特征。
 */
`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_compute.sv"

module tb_core_top();

    logic clk, rst_n;
    initial begin clk = 0; forever #5 clk = ~clk; end
    initial begin rst_n = 0; #50 rst_n = 1; end

    logic        cpu_we;
    logic[6:0]   cpu_addr;
    logic[31:0]  cpu_wdata;
    logic[31:0]  cpu_rdata;

    logic        dma_ifmap_en;
    logic[L2_IFMAP_AW-1:0]  dma_ifmap_addr;
    logic signed [7:0]      dma_ifmap_wdata [23];

    logic        dma_wgt_en;
    logic[L2_WEIGHT_AW-1:0] dma_wgt_addr;
    logic signed[7:0]       dma_wgt_wdata[16];

    logic        dma_bias_en;
    logic [3:0]  dma_bias_bank;
    logic[3:0]  dma_bias_addr;
    logic signed [31:0]      dma_bias_wdata;

    logic        dma_ext_ready;
    logic        dma_ext_valid;
    logic[31:0]  dma_ext_addr;
    logic signed [7:0]       dma_ext_wdata[16];
    logic        irq;

    assign dma_ext_ready = 1'b1;

    core_top u_core (
        .clk_i(clk), .rst_async_n_i(rst_n),
        .cpu_we_i(cpu_we), .cpu_addr_i(cpu_addr), .cpu_wdata_i(cpu_wdata), .cpu_rdata_o(cpu_rdata),
        .dma_ifmap_en_i(dma_ifmap_en), .dma_ifmap_addr_i(dma_ifmap_addr), .dma_ifmap_wdata_i(dma_ifmap_wdata),
        .dma_wgt_en_i(dma_wgt_en), .dma_wgt_addr_i(dma_wgt_addr), .dma_wgt_wdata_i(dma_wgt_wdata),
        .dma_bias_en_i(dma_bias_en), .dma_bias_bank_i(dma_bias_bank), .dma_bias_addr_i(dma_bias_addr), .dma_bias_wdata_i(dma_bias_wdata),
        .dma_ext_ready_i(dma_ext_ready), .dma_ext_valid_o(dma_ext_valid), .dma_ext_addr_o(dma_ext_addr), .dma_ext_wdata_o(dma_ext_wdata),
        .has_relu_i(1'b1), .has_scale_i(1'b1), .irq_o(irq)
    );

    // ====================================================================
    // 全局控制与状态变量
    // ====================================================================
    int   pending_start_y;
    int   pending_start_x;
    int   active_start_y ;
    int   active_start_x ;
    int   local_pool_row ;
    logic is_conv2_phase ;
    logic is_fc1_phase   ;

    // --- CONV Data ---
    logic [7:0]   img_in[0:28*28-1];
    logic [7:0]   padded_img[0:31][0:31];
    logic[47:0]  conv1_w[0:24];
    logic [31:0]  conv1_b [0:5];
    logic[127:0] conv2_w[0:149];
    logic[31:0]  conv2_b[0:15];
    logic signed[7:0] conv1_out[0:13][0:13][0:5];
    logic signed[7:0] conv2_out[0:4][0:4][0:15];

    // --- FC1 Data ---
    logic[7:0]   fc1_in_data[0:399];
    logic[127:0] fc1_w_data[0:3199];
    logic [31:0]  fc1_b_data[0:127];

    // 直接记录 8组 x 16行 = 128 个有效神经元
    logic signed [7:0] fc1_out_raw [0:7][0:15];

    initial begin
        pending_start_y = 0;
        pending_start_x = 0;
        active_start_y  = 0;
        active_start_x  = 0;
        local_pool_row  = 0;
        is_conv2_phase  = 1'b0;
        is_fc1_phase    = 1'b0;

        $readmemh("../../hardware/rtl/init_files/conv1/input_image.hex", img_in);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_weights.hex", conv1_w);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_bias.hex", conv1_b);
        $readmemh("../../hardware/rtl/init_files/conv2/conv2_weights.hex", conv2_w);
        $readmemh("../../hardware/rtl/init_files/conv2/conv2_bias.hex", conv2_b);

        // $readmemh("../../hardware/rtl/init_files/fc/fc1_ifmap.hex", fc1_in_data);
        $readmemh("../../hardware/rtl/init_files/fc/fc1_weights.hex", fc1_w_data);
        $readmemh("../../hardware/rtl/init_files/fc/fc1_bias.hex", fc1_b_data);

        for(int i=0; i<32; i++) begin
            for(int j=0; j<32; j++) begin
                if(i>=2 && i<30 && j>=2 && j<30)
                    padded_img[i][j] = img_in[(i-2)*28 + (j-2)];
                else
                    padded_img[i][j] = 8'h00;
            end
        end
    end

    task static cpu_write(input [6:0] addr, input[31:0] data);
        @(posedge clk);
            cpu_we <= 1'b1;
            cpu_addr <= addr;
            cpu_wdata <= data;
        @(posedge clk);
            cpu_we <= 1'b0;
    endtask

    task static set_dma_target(input logic wgt_sel, input logic bias_sel);
        logic [31:0] cfg_14;

        cfg_14 = 0;
        cfg_14[6] = bias_sel;
        cfg_14[1] = wgt_sel;
        cpu_write(7'h14, cfg_14);
        cpu_write(7'h00, 32'h0000_0100);

        @(posedge clk);
        @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);
    endtask

    task static dma_load_ifmap(input int start_in_y, input int start_in_x, input int num_in_y, input int num_in_x, input logic ping_pong);
        logic [31:0] cfg_14;
        int r, b;

        cfg_14 = 0;
        cfg_14[0] = ping_pong;
         cpu_write(7'h14, cfg_14);

        for (r=0; r<num_in_y; r++) begin
            @(posedge clk);
                dma_ifmap_en <= 1'b1;
                dma_ifmap_addr <= r[L2_IFMAP_AW-1:0];

            for (b=0; b<23; b++)
                dma_ifmap_wdata[b] <= (b < num_in_x) ? padded_img[start_in_y + r][start_in_x + b] : 8'h00;
        end
        @(posedge clk);
            dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start(input int num_out_y, input int num_out_x, input int num_in_x, input logic ping_pong);
        logic [31:0] cfg_14;
        logic[22:0] col_mask;

        // 【修复】：分离赋值，在运行时计算掩码
        col_mask = (1 << num_in_x) - 1;

        cpu_write(7'h10, {col_mask[15:0], 16'h003F});
        cpu_write(7'h50, {16'(num_out_x >> 1), 16'd6});
        cpu_write(7'h08, {16'(num_out_y), 16'd4});

        cfg_14 = 0;
        cfg_14[30:24] = col_mask[22:16];
        cfg_14[6] = 1'b1;
        cfg_14[1] = 1'b1;
        cfg_14[0] = ~ping_pong;
        cpu_write(7'h14, cfg_14);
        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0111);
    endtask

    task static dma_load_conv2_row(input int out_y, input logic ping_pong);
        logic[31:0] cfg_14;
        int l2_addr, ic, r, c;

        l2_addr = 0;
        cfg_14 = 0;
        cfg_14[0] = ping_pong;
        cpu_write(7'h14, cfg_14);

        for (ic = 0; ic < 6; ic++) begin
            for (r = 0; r < 5; r++) begin
                @(posedge clk);
                    dma_ifmap_en <= 1'b1;
                     dma_ifmap_addr <= l2_addr[L2_IFMAP_AW-1:0];
                     l2_addr++;

                for (c = 0; c < 23; c++)
                    dma_ifmap_wdata[c] <= (c < 14) ? conv1_out[out_y+r][c][ic] : 8'h00;
            end
        end
        @(posedge clk); dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start_conv2(input logic ping_pong);
        logic[31:0] cfg_14;

        cpu_write(7'h50, {16'd5, 16'd16});
        cpu_write(7'h08, {16'd1, 16'd1});
        cfg_14 = 0;
        cfg_14[6] = 1'b0;
        cfg_14[1] = 1'b0;
        cfg_14[0] = ~ping_pong;
        cpu_write(7'h14, cfg_14);
        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0119);
    endtask

    // ====================================================================
    // FC1 Tasks
    // ====================================================================
    task static set_cfg14(input logic w_sel, input logic b_sel, input logic i_sel);
        logic [31:0] cfg_14;

        cfg_14 = 0;
        cfg_14[30:24] = 7'h7F;
        cfg_14[6] = b_sel;
        cfg_14[1] = w_sel;
        cfg_14[0] = i_sel;
        cpu_write(7'h14, cfg_14);
    endtask

    task static dma_load_fc1_ifmap_run();
        int r, b; // 修复：内部变量声明提出来

        for (r = 0; r < 400; r++) begin
            @(posedge clk);
            dma_ifmap_en <= 1'b1;
            dma_ifmap_addr <= r[L2_IFMAP_AW-1:0];
            dma_ifmap_wdata[0] <= fc1_in_data[r]; // FC输入放Col 0
            for (b = 1; b < 23; b++) dma_ifmap_wdata[b] <= 8'h00;
        end
        @(posedge clk); dma_ifmap_en <= 1'b0;
    endtask

    task static dma_load_fc1_weight(input int group);
        int i, b; // 修复
        for (i = 0; i < 400; i++) begin
            @(posedge clk);
            dma_wgt_en <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b = 0; b < 16; b++) dma_wgt_wdata[b] <= fc1_w_data[group * 400 + i][b*8 +: 8];
        end
        @(posedge clk); dma_wgt_en <= 1'b0;
    endtask

    task static dma_load_fc1_bias(input int group);
        int b; // 修复

        for (b = 0; b < 16; b++) begin
            @(posedge clk);
            dma_bias_en <= 1'b1;
            dma_bias_bank <= b[3:0];
            dma_bias_addr <= 0;
            dma_bias_wdata <= fc1_b_data[group * 16 + b];
        end
        @(posedge clk); dma_bias_en <= 1'b0;
    endtask

    task static config_and_start_fc();
        cpu_write(7'h08, {16'd1, 16'd1});   // compute_num=1, tile_num=1
        cpu_write(7'h0C, 16'd1);            // ic_num=1
        cpu_write(7'h10, {16'hFFFF, 16'hFFFF}); // 启用 16行写入
        cpu_write(7'h34, 400);              // fc_len
        cpu_write(7'h3C, 400);              // win_fetch_len
        // 【修改点】：仅导出一列 (Col 0)，导出 16 行
        cpu_write(7'h50, {16'd1, 16'd16});  // activate_col=1, activate_row=16
        cpu_write(7'h00, 32'h0000_0103);
    endtask

    // ====================================================================
    // 主测试流程
    // ====================================================================
    initial begin
        // 修复：将所有 for 循环中用到的动态变量统一在 initial 顶部声明为静态局部变量
        int i, r, b, g;
        logic current_pp;
        logic compute_reads_ping;
        logic sel;

        cpu_we = 0; dma_ifmap_en = 0; dma_wgt_en = 0; dma_bias_en = 0;
        wait(rst_n == 1'b1);
        #100;
        watchdog(2ms, "DUT response timeout");

        $display("==================================================");
        $display("🚀 CONV1 -> CONV2 -> FC1 Simulation Started");
        $display("==================================================");

        // ================= CONV1 Phase =================
        set_dma_target(1'b0, 1'b0);
        for (i=0; i<25; i++) begin
            @(posedge clk);
                dma_wgt_en <= 1'b1; dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b=0; b<16; b++) dma_wgt_wdata[b] <= (b<6) ? conv1_w[i][b*8 +: 8] : 8'h00;
        end
        @(posedge clk);
            dma_wgt_en <= 1'b0;

        for (b=0; b<6; b++) begin
            @(posedge clk);
            dma_bias_en <= 1'b1; dma_bias_bank <= b[3:0]; dma_bias_addr <= 0; dma_bias_wdata <= conv1_b[b];
        end

        @(posedge clk);
        dma_bias_en <= 1'b0;

        cpu_write(7'h0C, 1);
        cpu_write(7'h30, {8'd6, 8'd16, 8'd5, 8'd5}); cpu_write(7'h3C, 25);

        dma_load_ifmap(0, 0, 20, 20, 1'b0); pending_start_y = 0; pending_start_x = 0; config_and_start(16, 16, 20, 1'b0);
        dma_load_ifmap(0, 16, 20, 16, 1'b1); pending_start_y = 0; pending_start_x = 16; config_and_start(16, 12, 16, 1'b1);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        dma_load_ifmap(16, 0, 16, 20, 1'b0); pending_start_y = 16; pending_start_x = 0; config_and_start(12, 16, 20, 1'b0);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        dma_load_ifmap(16, 16, 16, 16, 1'b1); pending_start_y = 16; pending_start_x = 16; config_and_start(12, 12, 16, 1'b1);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        $display("✅ CONV1 Phase Done.");

        // ================= CONV2 Phase =================
        is_conv2_phase = 1'b1;
        set_dma_target(1'b1, 1'b1);

        for (i=0; i<150; i++) begin
            @(posedge clk); dma_wgt_en <= 1'b1; dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b=0; b<16; b++) dma_wgt_wdata[b] <= conv2_w[i][b*8 +: 8];
        end
        @(posedge clk); dma_wgt_en <= 1'b0;
        for (b=0; b<16; b++) begin
            @(posedge clk); dma_bias_en <= 1'b1; dma_bias_bank <= b[3:0]; dma_bias_addr <= 0; dma_bias_wdata <= conv2_b[b];
        end
        @(posedge clk); dma_bias_en <= 1'b0;

        cpu_write(7'h0C, 6);
        cpu_write(7'h30, {8'd16, 8'd10, 8'd5, 8'd5});
        cpu_write(7'h3C, 25);
        cpu_write(7'h10, {14'h3FFF, 16'hFFFF});

        dma_load_conv2_row(0, 1'b0);
        pending_start_y = 0;
        config_and_start_conv2(1'b0);

        for (r = 1; r < 10; r++) begin
            current_pp = (r % 2 == 1);

            wait(irq == 1'b1);
            @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);
            dma_load_conv2_row(r, current_pp);
            pending_start_y = r;
            config_and_start_conv2(current_pp);
        end
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        $display("✅ CONV2 Phase Done.");

        // ================= FC1 Phase =================
        is_fc1_phase = 1'b1;
        $display("🚀 Starting FC1 Phase...");

        // 🆕 [FIX] Implement the dynamic Flatten logic (C, H, W layout mapping)
        // Flattens the 3D tensor conv2_out[5][5][16] -> 1D fc1_in_data[400]
        for (int ch = 0; ch < 16; ch++) begin
            for (int rr = 0; rr < 5; rr++) begin
                for (int cc = 0; cc < 5; cc++) begin
                    fc1_in_data[ch * 25 + rr * 5 + cc] = conv2_out[rr][cc][ch];
                end
            end
        end

        // 将 IFMap 存入 Ping Bank (只需加载1次)，并在计算中永远锁定读 Ping (i_sel = 0)
        set_cfg14(1'b1, 1'b1, 1'b1);
        // 🚨🚨🚨 【致命修复】：必须在这里插入硬件同步脉冲！🚨🚨🚨
        // 强制把刚才的 1'b1 写入 Active Bank，扭转 DMA MUX 的方向
        cpu_write(7'h00, 32'h0000_0100);
        @(posedge clk); @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);
        // 🚨🚨🚨==============================================🚨🚨🚨

        dma_load_fc1_ifmap_run();
        dma_load_fc1_weight(0);
        dma_load_fc1_bias(0);

        // 8 个组，计算 120 个输出 (最后 8 个为无效补齐数据)
        for (g = 0; g < 8; g++) begin
            compute_reads_ping = (g % 2 == 0);
            sel = compute_reads_ping ? 1'b0 : 1'b1; // sel=0 -> Compute读Ping，DMA写Pong

            // i_sel=0 保证无论 Ping-Pong 怎么切换，FC 输入特征图永远取 Ping Bank
            set_cfg14(sel, sel, 1'b0);

            config_and_start_fc();

            // 在后台通过 DMA 加载下一帧，掩盖长达 400 cycle 的延迟
            if (g < 7) begin
                dma_load_fc1_weight(g + 1);
                dma_load_fc1_bias(g + 1);
            end

            wait(irq == 1'b1);
            @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);
            $display("   - FC1 Group %0d computed.", g);
        end

        $display("✅ FC1 Phase Done.");
        export_results();
        $finish;
    end

    // ====================================================================
    // 智能监视器
    // ====================================================================
    int m_i;
    always @(posedge clk) begin
        if (u_core.u_csu.update_active) begin
            active_start_y <= pending_start_y;
            active_start_x <= pending_start_x;
            local_pool_row <= 0;
        end

        // CONV 监视
        if (u_core.u_csu.pool_valid_w && !is_fc1_phase) begin
            int oc      ;
            int act_col ;
            int act_row ;
            oc      = u_core.u_csu.pool_oc_idx;
            act_col = u_core.u_csu.cfg.activate_col;
            act_row = u_core.u_csu.cfg.activate_row;
            for (m_i = 0; m_i < 8; m_i++) begin
                if (m_i < act_col) begin
                    if (!is_conv2_phase) begin
                        conv1_out[active_start_y / 2 + local_pool_row][active_start_x / 2 + m_i][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end else begin
                        conv2_out[active_start_y / 2][m_i][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end
                end
            end
            if (!is_conv2_phase && oc == act_row - 1) local_pool_row <= local_pool_row + 1;
        end
    end

    // ====================================================================
    // FC 模式专属侦听器：死守 Column 0
    // ====================================================================
    int fc_tile_idx;
    int fc_row_idx;
    always @(posedge clk, negedge rst_n) begin
        if(!rst_n) begin
            fc_tile_idx <= '0;
            fc_row_idx  <= '0;
        end else begin
            if (is_fc1_phase && dma_ext_valid) begin
                // 抓取第 0 列的数据
                fc1_out_raw[fc_tile_idx][fc_row_idx] = dma_ext_wdata[0];

                // [修复]: 提前在到达 15 时就进行拦截，防止出现 16 导致数组越界吞数据
                if (fc_row_idx == 15) begin
                    fc_row_idx <= 0;
                    fc_tile_idx <= fc_tile_idx + 1;
                end else begin
                    fc_row_idx <= fc_row_idx + 1;
                end
            end
        end
    end

    // 导出所有结果
    task static export_results();
        int fd1, fd2, fd3;
        int r, c, k, grp, rr;

        logic [47:0] p1;
        logic [127:0] p2;

        // CONV 1
        fd1 = $fopen("tb_conv1_ofmap.hex", "w");
        for (r=0; r<14; r++) begin
            for (c=0; c<14; c++) begin
                p1 = 0; // 🆕 [FIX] Explicitly clear 'p1' for each spatial pixel
                for (k=0; k<6; k++) p1 |= ({40'd0, conv1_out[r][c][k]} & 48'hFF) << (k*8);
                $fdisplay(fd1, "%012x", p1);
            end
        end
        $fclose(fd1);

        // CONV 2
        fd2 = $fopen("tb_conv2_ofmap.hex", "w");
        for (r=0; r<5; r++) begin
            for (c=0; c<5; c++) begin
                p2 = 0; // 🆕 [FIX] Explicitly clear 'p2' for each spatial pixel
                for (k=0; k<16; k++) p2 |= ({120'd0, conv2_out[r][c][k]} & 128'hFF) << (k*8);
                $fdisplay(fd2, "%032x", p2);
            end
        end
        $fclose(fd2);

        // FC1 纯净输出 (自动去除最后 8 个废弃通道)
        fd3 = $fopen("tb_fc1_ofmap.hex", "w");
        for (grp = 0; grp < 8; grp++) begin
            for (rr = 0; rr < 16; rr++) begin
                // 只写入前 120 个真实神经元结果
                if ((grp * 16 + rr) < 120) begin
                    // 取出低 8 位，转成 2 字符 16 进制输出
                    $fdisplay(fd3, "%02x", fc1_out_raw[grp][rr] & 8'hFF);
                end
            end
        end
        $fclose(fd3);
        $display("✅ Files Exported Successfully!");
    endtask

    task automatic watchdog(input time timeout, input string msg = "Watchdog timeout!");
        fork begin #(timeout); $error("%s (timeout: %t)", msg, $time); $stop; end join_none
    endtask
endmodule


```

## Core
```systemverilog

/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 14:46:40
 * @LastEditTime: 2026-04-03 09:55:09
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/core/core_top.sv
 */

/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01
 * @Description: Accelerator Core Top Integration.
 *               - 缝合 CSU (Control), Memory (Storage), Compute (Execution) 三大子系统。
 *               - 形成对外极其干净的 3 大接口：CPU 寄存器总线、L2 DMA 填充总线、L2 DMA 写回总线。
 * @FilePath: /thesis/hardware/rtl/core_top.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_compute.sv"

module core_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // ====================================================================
    // 1. CPU 控制总线 (Register Configuration Interface)
    // ====================================================================
    input  logic                                cpu_we_i,
    input  logic [6:0]                          cpu_addr_i,
    input  logic [31:0]                         cpu_wdata_i,
    output logic [31:0]                         cpu_rdata_o,

    // ====================================================================
    // 2. 外部 DMA 写入总线 (填充 L2 SRAM 弹药库)
    // ====================================================================
    input  logic                                dma_ifmap_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_ifmap_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_ifmap_wdata_i [L2_IFMAP_BANK],

    input  logic                                dma_wgt_en_i,
    input  logic[L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed[BYTE_W-1:0]            dma_wgt_wdata_i [L2_WEIGHT_BANK],

    input  logic                                dma_bias_en_i,
    input  logic[L2_BIAS_BANK_AW-1:0]          dma_bias_bank_i,
    input  logic [L2_BIAS_AW-1:0]               dma_bias_addr_i,
    input  logic signed [WORD_W-1:0]            dma_bias_wdata_i,

    // ====================================================================
    // 3. 外部 DMA 读取总线 (提取 L2 OFMap 写回主存)
    // ====================================================================
    input  logic                                dma_ext_ready_i,
    output logic                                dma_ext_valid_o,
    output logic [WORD_W-1:0]                   dma_ext_addr_o,
    output logic signed [BYTE_W-1:0]            dma_ext_wdata_o[BANK_NUM_W],

    // ====================================================================
    // 4. 计算单元全局配置 (ReLU/量化使能等)
    // ====================================================================
    input  logic                                has_relu_i,
    input  logic                                has_scale_i,

    // ====================================================================
    // 5. 中断输出 (Task/Layer Done)
    // ====================================================================
    output logic                                irq_o
);

    // ====================================================================
    // 内部连线声明 (Internal Wire Declarations)
    // ====================================================================

    // --- A. CSU <-> Compute (控制与结果) ---
    logic                                       fc_mode_w;
    logic[BYTE_W-1:0]                          shift_num_w;
    logic                                       compute_preload_w;
    logic                                       compute_drain_w;
    logic                                       compute_final_valid_w;
    logic signed [BYTE_W-1:0]                   compute_final_data_w[BANK_NUM_W];

    // --- B. CSU <-> Memory (控制与寻址) ---
    logic                                       csu_l2_ifmap_rd_en_w;
    logic[L2_IFMAP_AW-1:0]                     csu_l2_ifmap_rd_addr_w;
    logic                                       csu_ifmap_sel_w;
    logic[L2_IFMAP_BANK-1:0]                   csu_ifmap_col_mask_w;

    logic                                       csu_l2_wgt_rd_en_w;
    logic[L2_WEIGHT_AW-1:0]                    csu_l2_wgt_rd_addr_w;
    logic                                       csu_wgt_sel_w;
    logic[L2_WEIGHT_BANK-1:0]                  csu_wgt_row_mask_w;

    logic                                       csu_l2_bias_rd_en_w;
    logic[L2_BIAS_AW-1:0]                      csu_l2_bias_rd_addr_w;
    logic                                       csu_bias_sel_w;

    logic                                       csu_ofmap_pp_sel_w;
    logic [BANK_NUM_W-1:0]                      csu_wb_col_mask_w;
    logic                                       csu_ofmap_wr_en_w;
    logic[3:0]                                 csu_ofmap_wr_addr_w;
    logic signed[BYTE_W-1:0]                   csu_ofmap_wr_data_w[BANK_NUM_W];
    logic                                       csu_ofmap_rd_en_w;
    logic[3:0]                                 csu_ofmap_rd_addr_w;
    logic signed[BYTE_W-1:0]                   ofmap_rd_data_w [BANK_NUM_W];

    // --- C. CSU <-> Memory (L1 状态握手) ---
    logic l1_ifmap_pop_w, l1_ifmap_reload_w;
    logic l1_ifmap_empty_w, l1_ifmap_full_w;
    logic conv_row_has_fed_w, conv_win_has_fed_w;

    logic l1_wgt_pop_w, l1_wgt_reload_w;
    logic l1_wgt_empty_w, l1_wgt_almost_full_w;

    logic l1_bias_pop_w;
    logic l1_bias_empty_w, l1_bias_full_w;
    logic [HALFWORD_W-1:0]                      csu_l1_ifmap_mask_w;

    // 从 CSU 导出的硬件滑窗参数 (供给 Memory Top 控制 Shift Reg)
    logic[KERNEL_WIDTH-1:0]                    kernel_w_w;
    logic[KERNEL_WIDTH-1:0]                    kernel_h_w;
    logic                                       is_multi_ic_w;

    // --- D. Memory <-> Compute (纯数据流) ---
    logic                                       ifmap_valid_w[BANK_NUM_W];
    logic signed [BYTE_W-1:0]                   ifmap_data_w  [BANK_NUM_W];
    logic                                       weight_valid_w[L1_WEIGHT_WIDTH];
    logic signed [BYTE_W-1:0]                   weight_data_w[L1_WEIGHT_WIDTH];
    logic signed [ACC_W-1:0]                    bias_data_w   [L1_BIAS_WIDTH];


    // ====================================================================
    // 实例化 1：控制中枢子系统 (CSU)
    // ====================================================================
    csu_top u_csu (
        .clk_i                  (clk_i),
        .rst_async_n_i          (rst_async_n_i),
        .cpu_we_i               (cpu_we_i),
        .cpu_addr_i             (cpu_addr_i),
        .cpu_wdata_i            (cpu_wdata_i),
        .cpu_rdata_o            (cpu_rdata_o),

        // Compute 控制
        .compute_preload_o      (compute_preload_w),
        .compute_drain_o        (compute_drain_w),
        .fc_mode_o              (fc_mode_w),
        .shift_num_o            (shift_num_w),
        .compute_win_done_i     (1'b0),                 // [悬空] CSU 内部已自生该信号
        .compute_final_valid_i  (compute_final_valid_w),
        .compute_final_data_i   (compute_final_data_w),

        // Memory 驱动寻址
        .csu_l2_ifmap_rd_en_o   (csu_l2_ifmap_rd_en_w),
        .csu_l2_ifmap_rd_addr_o (csu_l2_ifmap_rd_addr_w),
        .l2_ifmap_data_i        ('{default: '0}),       // Data doesn't go through CSU
        .csu_ifmap_sel_o        (csu_ifmap_sel_w),
        .csu_ifmap_col_mask_o   (csu_ifmap_col_mask_w),

        .csu_l2_wgt_rd_en_o     (csu_l2_wgt_rd_en_w),
        .csu_l2_wgt_rd_addr_o   (csu_l2_wgt_rd_addr_w),
        .l2_wgt_data_i          ('{default: '0}),       // Data doesn't go through CSU
        .csu_wgt_sel_o          (csu_wgt_sel_w),
        .csu_wgt_row_mask_o     (csu_wgt_row_mask_w),

        .csu_l2_bias_rd_en_o    (csu_l2_bias_rd_en_w),
        .csu_l2_bias_rd_addr_o  (csu_l2_bias_rd_addr_w),
        .csu_bias_sel_o         (csu_bias_sel_w),
        .l2_bias_data_i         ('{default: '0}),       // Data doesn't go through CSU

        .csu_ofmap_pp_sel_o     (csu_ofmap_pp_sel_w),
        .csu_wb_col_mask_o      (csu_wb_col_mask_w),
        .csu_ofmap_wr_en_o      (csu_ofmap_wr_en_w),
        .csu_ofmap_wr_addr_o    (csu_ofmap_wr_addr_w),
        .csu_ofmap_wr_data_o    (csu_ofmap_wr_data_w),
        .csu_ofmap_rd_en_o      (csu_ofmap_rd_en_w),
        .csu_ofmap_rd_addr_o    (csu_ofmap_rd_addr_w),
        .ofmap_rd_data_i        (ofmap_rd_data_w),

        // 参数投射
        .kernel_w_o             (kernel_w_w),
        .kernel_h_o             (kernel_h_w),
        .is_multi_ic_o          (is_multi_ic_w),

        // L1 Memory 握手
        .l1_ifmap_pop_o         (l1_ifmap_pop_w),
        .l1_ifmap_reload_o      (l1_ifmap_reload_w),
        .l1_ifmap_empty_i       (l1_ifmap_empty_w),
        .l1_ifmap_full_i        (l1_ifmap_full_w),
        .conv_row_has_fed_i     (conv_row_has_fed_w),
        .conv_win_has_fed_i     (conv_win_has_fed_w),
        .csu_l1_ifmap_mask_o    (csu_l1_ifmap_mask_w),

        .l1_wgt_pop_o           (l1_wgt_pop_w),
        .l1_wgt_reload_o        (l1_wgt_reload_w),
        .l1_wgt_empty_i         (l1_wgt_empty_w),
        .l1_wgt_almost_full_i   (l1_wgt_almost_full_w),

        .l1_bias_pop_o          (l1_bias_pop_w),
        .l1_bias_empty_i        (l1_bias_empty_w),
        .l1_bias_full_i         (l1_bias_full_w),

        // 外部 DMA 写回
        .dma_ext_ready_i        (dma_ext_ready_i),
        .dma_ext_valid_o        (dma_ext_valid_o),
        .dma_ext_addr_o         (dma_ext_addr_o),
        .dma_ext_wdata_o        (dma_ext_wdata_o),

        .irq_o                  (irq_o)
    );

    // ====================================================================
    // 实例化 2：存储子系统 (Memory)
    // ====================================================================
    memory_top u_memory (
        .clk_i                  (clk_i),
        .rst_async_n_i          (rst_async_n_i),

        // 外部 DMA 写入接口
        .dma_ifmap_en_i         (dma_ifmap_en_i),
        .dma_ifmap_addr_i       (dma_ifmap_addr_i),
        .dma_ifmap_wdata_i      (dma_ifmap_wdata_i),

        .dma_wgt_en_i           (dma_wgt_en_i),
        .dma_wgt_addr_i         (dma_wgt_addr_i),
        .dma_wgt_wdata_i        (dma_wgt_wdata_i),

        .dma_bias_en_i          (dma_bias_en_i),
        .dma_bias_bank_i        (dma_bias_bank_i),
        .dma_bias_addr_i        (dma_bias_addr_i),
        .dma_bias_wdata_i       (dma_bias_wdata_i),

        // 从 CSU 接收的控制与地址
        .csu_l2_ifmap_rd_en_i   (csu_l2_ifmap_rd_en_w),
        .csu_l2_ifmap_rd_addr_i (csu_l2_ifmap_rd_addr_w),
        .csu_ifmap_sel_i        (csu_ifmap_sel_w),
        .csu_ifmap_col_mask_i   (csu_ifmap_col_mask_w),
        .csu_l1_ifmap_pop_i     (l1_ifmap_pop_w),
        .csu_l1_ifmap_reload_i  (l1_ifmap_reload_w),
        .csu_is_multi_ic_i      (is_multi_ic_w),
        .fc_mode_i              (fc_mode_w),
        .kernel_w_i             (kernel_w_w),
        .kernel_h_i             (kernel_h_w),
        .csu_l1_ifmap_mask_i    (csu_l1_ifmap_mask_w),

        .csu_l2_wgt_rd_en_i     (csu_l2_wgt_rd_en_w),
        .csu_l2_wgt_rd_addr_i   (csu_l2_wgt_rd_addr_w),
        .csu_wgt_sel_i          (csu_wgt_sel_w),
        .csu_wgt_row_mask_i     (csu_wgt_row_mask_w),
        .csu_l1_wgt_pop_i       (l1_wgt_pop_w),
        .csu_l1_wgt_reload_i    (l1_wgt_reload_w),

        .csu_l2_bias_rd_en_i    (csu_l2_bias_rd_en_w),
        .csu_l2_bias_rd_addr_i  (csu_l2_bias_rd_addr_w),
        .csu_bias_sel_i         (csu_bias_sel_w),
        .reg_bias_base_addr_i   ('0),                   // 废弃不用，Memory_Top内部已修复
        .csu_l1_bias_pop_i      (l1_bias_pop_w),

        .csu_ofmap_pp_sel_i     (csu_ofmap_pp_sel_w),
        .csu_wb_col_mask_i      (csu_wb_col_mask_w),
        .csu_ofmap_wr_en_i      (csu_ofmap_wr_en_w),
        .csu_ofmap_wr_addr_i    (csu_ofmap_wr_addr_w),
        .csu_ofmap_wr_data_i    (csu_ofmap_wr_data_w),
        .csu_ofmap_rd_en_i      (csu_ofmap_rd_en_w),
        .csu_ofmap_rd_addr_i    (csu_ofmap_rd_addr_w),

        // 数据流向 Compute / 反馈给 CSU
        .ofmap_rd_data_o        (ofmap_rd_data_w),
        .ifmap_valid_o          (ifmap_valid_w),
        .ifmap_data_o           (ifmap_data_w),
        .weight_valid_o         (weight_valid_w),
        .weight_data_o          (weight_data_w),
        .bias_data_o            (bias_data_w),

        .l1_ifmap_full_o        (l1_ifmap_full_w),
        .l1_ifmap_empty_o       (l1_ifmap_empty_w),
        .l1_weight_almost_full_o(l1_wgt_almost_full_w),
        .l1_weight_empty_o      (l1_wgt_empty_w),
        .l1_bias_full_o         (l1_bias_full_w),
        .l1_bias_empty_o        (l1_bias_empty_w),
        .conv_row_has_fed_o     (conv_row_has_fed_w),
        .conv_win_has_fed_o     (conv_win_has_fed_w)
    );

    // ====================================================================
    // 实例化 3：脉动阵列计算核心 (Compute)
    // ====================================================================
    compute_top #(
        .ARRAY_H(16),
        .ARRAY_W(16),
        .INT_W  (8),
        .ACC_W  (32)
    ) u_compute (
        .clk_i                  (clk_i),
        .rst_async_n_i          (rst_async_n_i),

        .fc_mode_i              (fc_mode_w),
        // 全连接层下，广播通道 0 的数据给整个阵列
        .broadcast_feature_i    (ifmap_data_w[0]),

        .has_relu_i             (has_relu_i),
        .has_scale_i            (has_scale_i),
        .shift_num_i            (shift_num_w),

        .drain_en_i             (compute_drain_w),
        .preload_i              (compute_preload_w),

        // 阵列喂数端口
        .bias_i                 (bias_data_w),
        .din_west_valid_i       (weight_valid_w),
        .din_west_data_i        (weight_data_w),
        .din_west_ready_o       (), // Memory_top FWFT 设计，无需反压，零气泡吃数据

        .din_north_valid_i      (ifmap_valid_w),
        .din_north_data_i       (ifmap_data_w),
        .din_north_ready_o      (),

        // 最终计算结果流出 (To OFMap Scratchpad via WB Pipeline)
        .final_valid_o          (compute_final_valid_w),
        .final_data_o           (compute_final_data_w)
    );

endmodule : core_top

```

## Compute
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: The Ultimate Compute Subsystem Top.
 *               - 修复了 SystemVerilog 非合并数组隐式倒置连接的 Bug (统一为 [ARRAY_H])。
 *               - 修正了 Serial Bias 的注入顺序，确保 bias[0] 最后注入并停留在 row[0]。
 * @FilePath: /thesis/hardware/rtl/compute/compute_top/compute_top.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module compute_top #(
    parameter int ARRAY_H = 16,
    parameter int ARRAY_W = 16,
    parameter int INT_W   = 8,
    parameter int ACC_W   = 32
)(
    input  logic                                clk_i                           ,
    input  logic                                rst_async_n_i                   ,

    input  logic                                fc_mode_i                       ,
    // used in fc mode, connects to l1_ifmap_data[0]
    input  logic signed [INT_W-1:0]             broadcast_feature_i             ,
    input  logic                                has_relu_i                      ,
    input  logic                                has_scale_i                     ,
    input  logic [INT_W-1:0]                    shift_num_i                     ,

    input  logic                                drain_en_i                      ,

    input  logic                                preload_i                       ,
    input  logic signed [ACC_W-1:0]             bias_i [ARRAY_H]                ,
    input  logic                                din_west_valid_i[ARRAY_H]       ,
    input  logic signed [INT_W-1:0]             din_west_data_i [ARRAY_H]       ,
    output logic                                din_west_ready_o [ARRAY_H]      ,

    input  logic                                din_north_valid_i [ARRAY_W]     ,
    input  logic signed [INT_W-1:0]             din_north_data_i [ARRAY_W]      ,
    output logic                                din_north_ready_o [ARRAY_W]     ,

    output logic                                final_valid_o                   ,
    output logic signed [INT_W-1:0]             final_data_o[ARRAY_W]
);

    logic signed [ACC_W-1:0] array_drain_out [ARRAY_W];
    logic signed [INT_W-1:0] ppu_quant_out [ARRAY_W];
    logic                    deskew_valid_in [ARRAY_W];

    // ====================================================================
    // Serial Bias Preloading FSM
    // ====================================================================
    logic [4:0]                 preload_idx; // 改为正向递增计数器
    logic                       sys_preload_en;
    logic signed[ACC_W-1:0]    bias_shift_reg[ARRAY_H];
    logic signed[ACC_W-1:0]    bias_serial_in;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            preload_idx    <= '0;
            sys_preload_en <= 1'b0;
            for(int i = 0; i < ARRAY_H; i++) bias_shift_reg[i] <= '0;
        end else begin
            if (preload_i) begin
                sys_preload_en <= 1'b1;
                preload_idx    <= 5'd0;    // [Bug Fix] 从 0 开始计数
                bias_shift_reg <= bias_i;  // Latch dense vector
            end else if (sys_preload_en) begin
                if (preload_idx == 5'd15) begin
                    sys_preload_en <= 1'b0;
                end else begin
                    preload_idx <= preload_idx + 1'b1;
                end
            end
        end
    end

    // [Bug Fix] 明确注入顺序：preload_idx为0时注入[15]到达底层，为15时注入[0]停在顶层
    assign bias_serial_in = sys_preload_en ? bias_shift_reg[15 - preload_idx] : '0;

    // ====================================================================
    // Systolic Draining Engine
    // ====================================================================
    logic drain_en_sys[ARRAY_W];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for(int i = 0; i < ARRAY_W; i++) drain_en_sys[i] <= 1'b0;
        end else begin
            drain_en_sys[0] <= drain_en_i;
            for(int i = 1; i < ARRAY_W; i++) drain_en_sys[i] <= drain_en_sys[i-1];
        end
    end

    genvar c;
    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_deskew_valid
            assign deskew_valid_in[c] = drain_en_sys[c];
        end
    endgenerate

    // Module 1: 16x16 Systolic Array
    systolic_top #(
        .ARRAY_H(ARRAY_H),
        .ARRAY_W(ARRAY_W),
        .INT_W  (INT_W),
        .ACC_W  (ACC_W)
    ) u_systolic_array (
        .clk_i               (clk_i),
        .rst_async_n_i       (rst_async_n_i),
        .fc_mode_i           (fc_mode_i),
        .broadcast_feature_i (broadcast_feature_i),

        .preload_global_i    (sys_preload_en),
        .bias_serial_i       (bias_serial_in),
        .drain_en_i          (drain_en_sys),

        .din_west_valid_i    (din_west_valid_i),
        .din_west_data_i     (din_west_data_i),
        .din_west_ready_o    (din_west_ready_o),
        .din_north_valid_i   (din_north_valid_i),
        .din_north_data_i    (din_north_data_i),
        .din_north_ready_o   (din_north_ready_o),

        .dout_east_valid_o   (),
        .dout_east_data_o    (),
        .dout_east_ready_i   ('{default: 1'b1}),
        .dout_south_valid_o  (),
        .dout_south_data_o   (),
        .dout_south_ready_i  ('{default: 1'b1}),

        .drain_out_o         (array_drain_out)
    );

    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_ppu_array
            post_process u_ppu (
                .acc_raw_i   (array_drain_out[c]),
                .has_relu_i  (has_relu_i),
                .has_scale_i (has_scale_i),
                .shift_num_i (shift_num_i),
                .quant_o     (ppu_quant_out[c])
            );
        end
    endgenerate

    deskew_fifo #(.ARRAY_W(ARRAY_W), .DATA_W(INT_W)) u_deskew_fifo (
        .clk_i         (clk_i),
        .rst_async_n_i (rst_async_n_i),
        .din_valid_i   (deskew_valid_in),
        .din_data_i    (ppu_quant_out),
        .dout_valid_o  (final_valid_o),
        .dout_data_o   (final_data_o)
    );

endmodule : compute_top
```

## Memory
### Memory Top
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 11:12:46
 * @LastEditTime: 2026-04-03 14:13:15
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/memory/memory_top.sv
 */
/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01
 * @Description: Integrated Memory Subsystem Top-Level.
 *               - Hierarchical Structure: L2 Centralized Buffers + L1 Array-Private Buffers.
 *               - Dataflow: DRAM -> DMA -> L2 -> AGU -> L1 -> Systolic Array.
 *               - Features: Ping-Pong Double Buffering, Skew Alignment, Halo Prefetching.
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module memory_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // ====================================================================
    // 1. 系统 DMA 接口 (填充 L2 存储器)
    // ====================================================================
    // L2 IFMap 加载端口
    input  logic                                dma_ifmap_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_ifmap_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_ifmap_wdata_i [L2_IFMAP_BANK],

    // L2 Weight 加载端口
    input  logic                                dma_wgt_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_wdata_i [L2_WEIGHT_BANK],

    // L2 Bias 加载端口
    input  logic                                dma_bias_en_i,
    input  logic [L2_BIAS_BANK_AW-1:0]          dma_bias_bank_i,
    input  logic [L2_BIAS_AW-1:0]               dma_bias_addr_i,
    input  logic signed [WORD_W-1:0]            dma_bias_wdata_i,

    // ====================================================================
    // 2. CSU 控制接口 (驱动 L2 地址与 L1 握手)
    // ====================================================================
    // IFMap 路径控制
    input  logic                                csu_l2_ifmap_rd_en_i,
    input  logic [L2_IFMAP_AW-1:0]              csu_l2_ifmap_rd_addr_i,
    input  logic                                csu_ifmap_sel_i,
    input  logic [L2_IFMAP_BANK-1:0]            csu_ifmap_col_mask_i,
    input  logic                                csu_l1_ifmap_pop_i,
    input  logic                                csu_l1_ifmap_reload_i,
    input  logic                                csu_is_multi_ic_i,
    input  logic                                fc_mode_i,
    input  logic [KERNEL_WIDTH-1:0]             kernel_w_i,
    input  logic [KERNEL_WIDTH-1:0]             kernel_h_i,
    input  logic [HALFWORD_W-1:0]               csu_l1_ifmap_mask_i,

    // Weight 路径控制
    input  logic                                csu_l2_wgt_rd_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             csu_l2_wgt_rd_addr_i,
    input  logic                                csu_wgt_sel_i,
    input  logic [L2_WEIGHT_BANK-1:0]           csu_wgt_row_mask_i,
    input  logic                                csu_l1_wgt_pop_i,
    input  logic                                csu_l1_wgt_reload_i,

    // Bias 路径控制
    input  logic                                csu_l2_bias_rd_en_i,
    input  logic [L2_BIAS_AW-1:0]               csu_l2_bias_rd_addr_i,
    input  logic                                csu_bias_sel_i  ,
    input  logic [L2_BIAS_AW-1:0]               reg_bias_base_addr_i,
    input  logic                                csu_l1_bias_pop_i,

    // OFMap (Scratchpad) 路径控制
    input  logic                                csu_ofmap_pp_sel_i,
    input  logic [BANK_NUM_W-1:0]               csu_wb_col_mask_i,
    input  logic                                csu_ofmap_wr_en_i,
    input  logic [3:0]                          csu_ofmap_wr_addr_i,
    input  logic signed [BYTE_W-1:0]            csu_ofmap_wr_data_i [BANK_NUM_W],
    input  logic                                csu_ofmap_rd_en_i,
    input  logic [3:0]                          csu_ofmap_rd_addr_i,

    // ====================================================================
    // 3. 计算核心输出接口 (To Compute Top / Systolic Array)
    // ====================================================================
    output logic                                ifmap_valid_o [BANK_NUM_W],
    output logic signed [BYTE_W-1:0]            ifmap_data_o  [BANK_NUM_W],
    output logic                                weight_valid_o[L1_WEIGHT_WIDTH],
    output logic signed [BYTE_W-1:0]            weight_data_o [L1_WEIGHT_WIDTH],
    output logic signed [ACC_W-1:0]             bias_data_o   [L1_BIAS_WIDTH],

    // OFMap Buffer 读回数据 (用于 Pooling 或 DMA 写回)
    output logic signed [BYTE_W-1:0]            ofmap_rd_data_o [BANK_NUM_W],

    // ====================================================================
    // 4. 反压状态输出 (To CSU FSM)
    // ====================================================================
    output logic                                l1_ifmap_full_o, l1_ifmap_empty_o,
    output logic                                l1_weight_almost_full_o, l1_weight_empty_o,
    output logic                                l1_bias_full_o, l1_bias_empty_o,
    output logic                                conv_row_has_fed_o, conv_win_has_fed_o
);

    // ====================================================================
    // A. L2 存储层实例化 (Centralized Storage)
    // ====================================================================

    // A1. L2 IFMap Buffer (23 Banks)
    logic l2_ifmap_valid_w;
    logic [L2_IFMAP_BANK-1:0] l2_ifmap_we_w;
    logic signed [BYTE_W-1:0] l2_ifmap_data_w [L2_IFMAP_BANK];

    l2memory_ifmap_buffer u_l2_ifmap (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .ifmap_sel_i(csu_ifmap_sel_i),
        .ifmap_col_mask_i(csu_ifmap_col_mask_i),
        .agu_ifmap_rd_en_i(csu_l2_ifmap_rd_en_i),
        .agu_ifmap_addr_i(csu_l2_ifmap_rd_addr_i),
        .l2_ifmap_valid_o(l2_ifmap_valid_w),
        .l2_ifmap_we_o(l2_ifmap_we_w),
        .l2_ifmap_data_o(l2_ifmap_data_w),
        .dma_en_i(dma_ifmap_en_i),
        .dma_addr_i(dma_ifmap_addr_i),
        .dma_wdata_i(dma_ifmap_wdata_i)
    );

    // A2. L2 Weight Buffer (16 Banks)
    logic l2_wgt_valid_w;
    logic [L2_WEIGHT_BANK-1:0] l2_wgt_we_w;
    logic signed [BYTE_W-1:0] l2_wgt_data_w [L2_WEIGHT_BANK];

    l2memory_weight_buffer u_l2_weight (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .pingpong_sel_i(csu_wgt_sel_i),
        .row_mask_i(csu_wgt_row_mask_i),
        .dma_wgt_valid_i(dma_wgt_en_i),
        .dma_wgt_addr_i(dma_wgt_addr_i),
        .dma_wgt_data_i(dma_wgt_wdata_i),
        .agu_wgt_rd_en_i(csu_l2_wgt_rd_en_i),
        .agu_wgt_addr_i(csu_l2_wgt_rd_addr_i),
        .l2_weight_valid_o(l2_wgt_valid_w),
        .l2_weight_we_o(l2_wgt_we_w),
        .l2_weight_data_o(l2_wgt_data_w)
    );

    // A3. L2 Bias Buffer (16 Banks)
    logic signed [WORD_W-1:0] l2_bias_data_vec_w [L2_BIAS_BANK];

    // memory_top.sv 内部
    l2memory_bias_buffer u_l2_bias (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .bias_bank_sel_i(csu_bias_sel_i),
        .l2_bias_wr_en_i(dma_bias_en_i),
        .l2_bias_wr_bank_i(dma_bias_bank_i),
        .l2_bias_wr_addr_i(dma_bias_addr_i),
        .l2_bias_wr_data_i(dma_bias_wdata_i),
        .agu_bias_rd_en_i(csu_l2_bias_rd_en_i),
        .agu_bias_rd_addr_i(csu_l2_bias_rd_addr_i),
        .l2_bias_data_vec_o(l2_bias_data_vec_w)
    );

    // A4. L2 OFMapScratchpad (16x16)
    l2memory_ofmap_buffer u_l2_ofmap (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .ofmap_pp_sel_i(csu_ofmap_pp_sel_i),
        .wb_col_mask_i(csu_wb_col_mask_i),
        .agu_wb_wr_en_i(csu_ofmap_wr_en_i),
        .agu_wb_addr_i(csu_ofmap_wr_addr_i),
        .agu_wb_data_i(csu_ofmap_wr_data_i),
        .pool_dma_rd_en_i(csu_ofmap_rd_en_i),
        .pool_dma_rd_addr_i(csu_ofmap_rd_addr_i),
        .pool_dma_rd_data_o(ofmap_rd_data_o)
    );

    // ====================================================================
    // B. L1 存储层实例化 (Pulsed Skew/FIFO)
    // ====================================================================

    // B1. L1 IFMap Buffer (Skew Engine + 2D Shift Register)
    l1memory_ifmap_buffer #(
        .SR_CHAIN_WIDTH(BANK_NUM_W) // 16
    ) u_l1_ifmap (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .fc_mode_i(fc_mode_i),
        .skew_en_i(1'b1), // 默认开启脉动对齐
        .kernel_w_i(kernel_w_i),
        .kernel_h_i(kernel_h_i),
        .l1_ifmap_mask_i(csu_l1_ifmap_mask_i),
        .conv_row_has_fed_o(conv_row_has_fed_o),
        .conv_win_has_fed_o(conv_win_has_fed_o),
        .pop_i(csu_l1_ifmap_pop_i),
        .reload_i(csu_l1_ifmap_reload_i),
        .is_multi_input_channels_i(csu_is_multi_ic_i),
        .l2_ifmap_valid_i(l2_ifmap_valid_w),
        .l2_ifmap_we_i(l2_ifmap_we_w),
        .l2_ifmap_data_i(l2_ifmap_data_w),
        .l1_ifmap_full_o(l1_ifmap_full_o),
        .l1_ifmap_empty_o(l1_ifmap_empty_o),
        .ifmap_valid_o(ifmap_valid_o),
        .ifmap_data_o(ifmap_data_o)
    );

    // B2. L1 Weight Buffer (Skew Engine)
    l1memory_weight_buffer u_l1_weight (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .fc_mode_i(fc_mode_i),
        .skew_en_i(1'b1),
        .reload_i(csu_l1_wgt_reload_i),
        .pop_i(csu_l1_wgt_pop_i),
        .l1_weight_mask_i(csu_wgt_row_mask_i),
        .l2_weight_valid_i(l2_wgt_valid_w),
        .l2_weight_we_i(l2_wgt_we_w),
        .l2_weight_data_i(l2_wgt_data_w),
        .l1_weight_almost_full_o(l1_weight_almost_full_o),
        .l1_weight_empty_o(l1_weight_empty_o),
        .weight_valid_o(weight_valid_o),
        .weight_data_o(weight_data_o)
    );

    // B3. L1 Bias Buffer (Vector FIFO)
    l1memory_bias_buffer u_l1_bias (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .l2_bias_valid_i(csu_l2_bias_rd_en_i),
        .l2_bias_we_i(csu_wgt_row_mask_i),
        .l2_bias_data_i(l2_bias_data_vec_w),
        .l1_bias_full_o(l1_bias_full_o),
        .l1_bias_empty_o(l1_bias_empty_o),
        .preload_pulse_i(csu_l1_bias_pop_i),
        .preload_mask_i(csu_wgt_row_mask_i),
        .l1_bias_data_o(bias_data_o)
    );

endmodule : memory_top

```

### L1 Memory
#### l1memory_bias_buffer.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-23 19:25:21
 * @LastEditTime: 2026-03-31 14:37:32
 * @LastEditors: Qiao Zhang
 * @Description: L1 Bias Buffer (Masked Prefetch Vector FIFO).
 *               - Implements a First-Word Fall-Through (FWFT) FIFO to provide zero-latency data for the Compute Top.
 *               - Uses unified pointers to maintain spatial synchronization across all 16 channels (BANK_NUM_H).
 *               - Supports per-channel Write Masking (l2_bias_we_i) to handle layers with fewer than 16 output channels.
 *               - Supports per-channel Output Masking (preload_mask_i) for Operand Isolation, preventing unnecessary power consumption in the array.
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_bias_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1memory_bias_buffer (
    input  logic                          clk_i,
    input  logic                          rst_async_n_i,

    // ============================================================
    // 1. L2 Write Interface (Push from L2 Memory / DMA)
    // ============================================================
    // Global write enable from CSU
    input  logic                          l2_bias_valid_i,
    // Per-channel write mask (16-bit)
    input  logic [L1_BIAS_WIDTH-1:0]      l2_bias_we_i,
    // Dense bias vector input (16 x 32-bit)
    input  logic signed [ACC_W-1:0]       l2_bias_data_i [L1_BIAS_WIDTH],

    // FIFO Status Flags for CSU Flow Control
    output logic                          l1_bias_full_o,
    output logic                          l1_bias_empty_o,

    // ============================================================
    // 2. Compute Top Interface (Pop / Read)
    // ============================================================
    // Global pop trigger (connected to compute_top.preload_i)
    input  logic                          preload_pulse_i,
    // Per-channel output mask for the current layer
    input  logic [L1_BIAS_WIDTH-1:0]      preload_mask_i,

    // Bias vector output to the Systolic Array
    output logic signed [ACC_W-1:0]       l1_bias_data_o [L1_BIAS_WIDTH]
);

    // Physical Memory: 16-deep FIFO, each entry is a 16-channel vector
    logic signed [ACC_W-1:0] mem [L1_BIAS_DEPTH][L1_BIAS_WIDTH];

    // Unified pointers with wrap-around bit for status detection
    logic [L1_BIAS_AW:0] wr_ptr;
    logic [L1_BIAS_AW:0] rd_ptr;

    // -------------------------------------------------------------------------
    // FIFO Status Logic
    // -------------------------------------------------------------------------
    // Empty: Read and Write pointers are identical
    assign l1_bias_empty_o = (wr_ptr == rd_ptr);

    // Full: Indices match but wrap-around bits differ
    assign l1_bias_full_o  = (wr_ptr[L1_BIAS_AW] != rd_ptr[L1_BIAS_AW]) &&
                             (wr_ptr[L1_BIAS_AW-1:0] == rd_ptr[L1_BIAS_AW-1:0]);

    // -------------------------------------------------------------------------
    // Write Logic with Per-Channel Masking
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : write_fifo
        if (!rst_async_n_i) begin
            wr_ptr <= '0;
        end else begin
            // Write incoming L2 data if FIFO is not full
            if (l2_bias_valid_i && !l1_bias_full_o) begin
                for (int i = 0; i < L1_BIAS_WIDTH; i++) begin
                    // Only write to channels enabled by the L2 write mask.
                    // Unmasked channels are set to 0 to prevent data leakage.
                    if (l2_bias_we_i[i]) begin
                        mem[wr_ptr[L1_BIAS_AW-1:0]][i] <= l2_bias_data_i[i];
                    end else begin
                        mem[wr_ptr[L1_BIAS_AW-1:0]][i] <= '0;
                    end
                end
                // Increment write pointer for the entire vector
                wr_ptr <= wr_ptr + 1'b1;
            end
        end
    end : write_fifo

    // -------------------------------------------------------------------------
    // Read Pointer Update (Pop)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : read_fifo
        if (!rst_async_n_i) begin
            rd_ptr <= '0;
        end else begin
            // Increment read pointer when Compute Top captures the current vector
            if (preload_pulse_i && !l1_bias_empty_o) begin
                rd_ptr <= rd_ptr + 1'b1;
            end
        end
    end : read_fifo

    // -------------------------------------------------------------------------
    // Output Logic with Operand Isolation (Power Optimization)
    // -------------------------------------------------------------------------
    // First-Word Fall-Through (FWFT): Data at current rd_ptr is always visible.
    // If the channel is masked out, we drive 0 to prevent the PE logic
    // from toggling, effectively saving dynamic power (Operand Isolation).
    always_comb begin
        for (int i = 0; i < L1_BIAS_WIDTH; i++) begin
            if (preload_mask_i[i] && !l1_bias_empty_o) begin
                l1_bias_data_o[i] = mem[rd_ptr[L1_BIAS_AW-1:0]][i];
            end else begin
                // Drive constant 0 for disabled channels or when FIFO is empty
                l1_bias_data_o[i] = '0;
            end
        end
    end

endmodule : l1memory_bias_buffer
```

#### l1memory_ifmap_buffer
```systemverilog

/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-25
 * @Description: L1 Input Feature Map (IFMap) Buffer & Wavefront Generator.
 *
 *               ================ Architecture Overview ================
 *               This module bridges the L2 SRAM and the Compute Array (Systolic Array),
 *               handling the complex data-formatting requirements of 2D Convolutions
 *               and Fully Connected (FC) layers.
 *
 *               Key Subsystems:
 *               1. FWFT Elastic FIFO:
 *                  - Buffers wide memory fetches from L2 to hide SRAM read latency.
 *                  - Supports precise "pointer backtracking". In CNNs, sliding windows
 *                    overlap, so the same data row must be read multiple times.
 *               2. Serializing FSM (Shift Register):
 *                  - L2 provides a wide vector (e.g., 16 pixels + padding).
 *                  - The FSM shifts this vector horizontally by 1 element per cycle,
 *                    creating the KxK sliding window effect in hardware.
 *               3. Look-ahead Dataflow (0-Bubble):
 *                  - Combinational bypasses allow computation to start on the exact
 *                    same cycle data pops from the FIFO, eliminating pipeline bubbles.
 *               4. Diagonal Skew Engine:
 *                  - Systolic Arrays require inputs to arrive in a staggered "staircase"
 *                    (diagonal wavefront) so data aligns spatially and temporally.
 *                    Bank 0 is delayed 0 cycles, Bank 1 by 1 cycle, Bank N by N cycles.
 *               5. FC Bypass & Operand Isolation:
 *                  - For FC layers (1x1 operations without sliding), data routes
 *                    directly to Column 0.
 *                  - Unused columns are strictly zeroed out to prevent downstream
 *                    combinational logic from toggling (saving dynamic power).
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_ifmap_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1memory_ifmap_buffer #(
    parameter int SR_CHAIN_WIDTH = BANK_NUM_W // Number of columns feeding into the compute array
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Control and Status Unit (CSU) Interface
    // ====================================================================
    input  logic                        fc_mode_i,               // High for Fully Connected layers (bypasses shifting/skew)
    input  logic                        skew_en_i,               // High to enable diagonal staircase delay (Systolic Array mode)
    input  logic [KERNEL_WIDTH-1:0]     kernel_w_i,              // Filter width (K_w)
    input  logic [KERNEL_WIDTH-1:0]     kernel_h_i,              // Filter height (K_h)
    input  logic [BANK_NUM_W-1:0]       l1_ifmap_mask_i,         // Bitmask for active columns (1 = active, 0 = isolate)

    output logic                        conv_row_has_fed_o,        // Flags that 1 full row of a filter window has been processed
    output logic                        conv_win_has_fed_o,        // Flags that an entire KxK window has been processed

    input  logic                        pop_i,                   // Pull request from the downstream compute array
    input  logic                        reload_i,                // Synchronous reset/flush for the FIFO pointers
    input  logic                        is_multi_input_channels_i, // High if switching across channels (alters pointer backtracking)

    // ====================================================================
    // 2. L2 IFMAP SRAM Interface (Producer)
    // ====================================================================
    input  logic                        l2_ifmap_valid_i,        // High when incoming data from L2 is valid
    input  logic [L1_IFMAP_WIDTH-1:0]   l2_ifmap_we_i,           // Byte/Word enable mask for L2 data
    input  logic signed [INT_W-1:0]     l2_ifmap_data_i[L1_IFMAP_WIDTH], // Wide parallel data fetched from L2

    output logic                        l1_ifmap_full_o,         // Backpressure signal to L2 (stop sending)
    output logic                        l1_ifmap_empty_o,        // Status signal indicating no data available

    // ====================================================================
    // 3. Compute Array Interface (Consumer)
    // ====================================================================
    output logic                        ifmap_valid_o[SR_CHAIN_WIDTH], // Valid flag for each respective column
    output logic signed [INT_W-1:0]     ifmap_data_o[SR_CHAIN_WIDTH]   // Data heading into the Systolic Array MACs
);

    // ====================================================================
    // PART 1: FWFT Elastic FIFO & Pointer Management
    // ====================================================================
    // Memory array for the FIFO. Sized to hold `L1_IFMAP_DEPTH` rows,
    // where each row is a wide vector of `L1_IFMAP_WIDTH` elements.
    logic signed [INT_W-1:0] mems[L1_IFMAP_DEPTH][L1_IFMAP_WIDTH];

    // Combinational output of the FIFO (First-Word Fall-Through)
    logic signed [INT_W-1:0] fwft_data[L1_IFMAP_WIDTH];

    // Pointers for circular buffer management
    logic [L1_IFMAP_AW:0] wr_ptr;        // Write pointer (L2 side)
    logic [L1_IFMAP_AW:0] rd_ptr;        // Read pointer (Compute side)
    logic [L1_IFMAP_AW:0] win_start_ptr; // "Anchor" pointer. Remembers the start of the current sliding window

    // FIFO utilization logic (uses extra MSB to distinguish Full vs Empty)
    logic [L1_IFMAP_AW:0] fifo_used;
    assign fifo_used = wr_ptr - win_start_ptr;

    assign l1_ifmap_full_o  = (fifo_used >= (L1_IFMAP_DEPTH - 1));
    assign l1_ifmap_empty_o = (wr_ptr == rd_ptr);

    // Internal handshake flags
    logic push, pop_fifo, load_en, shift_en;

    assign push     = l2_ifmap_valid_i && (fifo_used < L1_IFMAP_DEPTH); // Accept data if valid and not full
    assign pop_fifo = pop_i && (!l1_ifmap_empty_o);         // Extract data if requested and available

    // ====================================================================
    // FIFO Pointer Control with 2D Window Backtracking Logic
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fifo_pointers
        if (!rst_async_n_i) begin
            wr_ptr        <= '0;
            rd_ptr        <= '0;
            win_start_ptr <= '0;
        end else begin
            // 剥离 Reload 与 Push 的绝对互斥，允许 Reload 当拍进行首个有效数据的抓取
            if (reload_i) begin
                win_start_ptr <= '0;
                rd_ptr        <= '0;
                if (push) begin
                    for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                        mems[0][i] <= l2_ifmap_we_i[i] ? l2_ifmap_data_i[i] : '0;
                    end
                    wr_ptr <= (L1_IFMAP_AW+1)'(1); // 复位同时写入首个数据
                end else begin
                    wr_ptr <= '0;
                end
            end else begin
                if (push) begin
                    for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                        mems[wr_ptr[L1_IFMAP_AW-1:0]][i] <= l2_ifmap_we_i[i] ? l2_ifmap_data_i[i] : '0;
                    end
                    wr_ptr <= wr_ptr + 1'b1;
                end

                if (!fc_mode_i) begin
                    if (conv_win_has_fed_o) begin
                        if (!is_multi_input_channels_i) begin
                            win_start_ptr <= win_start_ptr + 1'b1;
                            rd_ptr        <= win_start_ptr + 1'b1;
                        end else begin
                            if (pop_fifo) rd_ptr <= rd_ptr + 1'b1;
                        end
                    end else if (pop_fifo) begin
                        rd_ptr <= rd_ptr + 1'b1;
                    end
                end else begin
                    if (pop_fifo) begin
                        rd_ptr        <= rd_ptr + 1'b1;
                        win_start_ptr <= win_start_ptr + 1'b1;
                    end
                end
            end
        end
    end : fifo_pointers

    // FWFT Output: Asynchronously expose the memory array output based on current rd_ptr.
    // This removes 1 cycle of latency, allowing 0-bubble pipeline stalls.
    always_comb begin
        for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr[L1_IFMAP_AW-1:0]][i];
        end
    end

    // ====================================================================
    // PART 2: Shift Register FSM (Row Sliding & Concatenation)
    // ====================================================================
    // This FSM takes a wide IFMAP row and shifts it cycle-by-cycle to feed
    // the compute array, imitating a horizontal sliding window (Width = K_w).
    typedef enum logic {
        IDLE,  // Wait for request; Load wide row from FIFO when requested
        SHIFT  // Shift the loaded row left by 1 element per cycle
    } sr_state_t;

    sr_state_t sr_state_q, sr_state_d;

    logic[KERNEL_WIDTH-1:0] cnt_k_w; // Tracks horizontal shifts (columns in window)
    logic[KERNEL_WIDTH-1:0] row_cnt; // Tracks vertical shifts (rows in window)

    // FSM State and Counter Updates
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            sr_state_q <= IDLE;
            cnt_k_w    <= '0;
            row_cnt    <= '0;
        end else if (reload_i) begin
            sr_state_q <= IDLE;
            cnt_k_w    <= '0;
            row_cnt    <= '0;
        end else begin
            sr_state_q <= sr_state_d;

            if (!fc_mode_i) begin
                // Track Window Width (K_w)
                // If a new row is loaded and K_w > 1, start counting shifts
                if (sr_state_q == IDLE && load_en && (kernel_w_i > 1)) begin
                    cnt_k_w <= '0;
                end else if (sr_state_q == SHIFT) begin
                    cnt_k_w <= cnt_k_w + 1'b1;
                end

                // Track Window Height (K_h)
                // Whenever a full row is finished shifting, increment the row counter
                if (conv_row_has_fed_o) begin
                    if (row_cnt == kernel_h_i - 1'b1) row_cnt <= '0;
                    else                              row_cnt <= row_cnt + 1'b1;
                end
            end
        end
    end

    // FSM Next-State Logic and Flag Generation
    always_comb begin
        sr_state_d         = sr_state_q;
        conv_row_has_fed_o = 1'b0;
        conv_win_has_fed_o = 1'b0;
        load_en            = 1'b0;
        shift_en           = 1'b0;

        if (!fc_mode_i) begin
            case (sr_state_q)
                IDLE: begin
                    // Compute array is ready (`pop_i`) AND data is available
                    if (pop_i && !l1_ifmap_empty_o) begin
                        load_en = 1'b1; // Load fresh wide vector from FIFO into Shift Register

                        if (kernel_w_i == 1) begin
                            // Special Case: 1xN Convolution. No shifting required.
                            conv_row_has_fed_o = 1'b1;
                            if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1;
                        end else begin
                            // Standard Case: Move to SHIFT to start sliding horizontally
                            sr_state_d = SHIFT;
                        end
                    end
                end

                SHIFT: begin
                    shift_en = 1'b1; // Trigger shift register to move data left

                    // Note: cnt_k_w reaches (kernel_w_i - 2) because IDLE cycle provides the 1st element
                    if (cnt_k_w == kernel_w_i - 2) begin
                        conv_row_has_fed_o = 1'b1; // Finished shifting this row
                        if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1; // Finished all rows
                        sr_state_d = IDLE;       // Go back to fetch the next row
                    end
                end
            endcase
        end
    end

    // The actual hardware Shift Register
    logic signed[INT_W-1:0] sr_chain[L1_IFMAP_WIDTH];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int i = 0; i < L1_IFMAP_WIDTH; i++) sr_chain[i] <= '0;
        end else if (!fc_mode_i) begin
            if (load_en) begin
                // Parallel Load: Snatch the full FWFT width directly
                for (int i = 0; i < L1_IFMAP_WIDTH; i++) sr_chain[i] <= fwft_data[i];
            end else if (shift_en) begin
                // Serial Shift: Move everything down by 1 index (sliding window right)
                for (int i = 0; i < L1_IFMAP_WIDTH - 1; i++) sr_chain[i] <= sr_chain[i+1];
                sr_chain[L1_IFMAP_WIDTH-1] <= '0;
            end
        end
    end

    // ====================================================================
    // PART 3: Skew Engine & FC Bypass Routing
    // ====================================================================
    logic signed [INT_W-1:0] head_data [BANK_NUM_W];
    logic                    head_valid[BANK_NUM_W];

    // Data Selection (Muxing) before Skew
    always_comb begin
        for (int i = 0; i < BANK_NUM_W; i++) begin
            if (fc_mode_i) begin
                // FC Mode: Only Bank 0 receives data directly from the FIFO.
                // All other banks are isolated to 0 to save dynamic power.
                head_data[i]  = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]) ? fwft_data[0] : '0;
                head_valid[i] = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]);
            end else begin
                // CONV Mode: Select between raw FWFT data (cycle 0) or Shifted data (cycle 1+)
                logic signed [INT_W-1:0] current_val;
                if (load_en)       current_val = fwft_data[i];
                else if (shift_en) current_val = sr_chain[i+1];
                else               current_val = '0;

                // Apply Operand Isolation mask
                head_data[i]  = l1_ifmap_mask_i[i] ? current_val : '0;
                head_valid[i] = (load_en || shift_en) && l1_ifmap_mask_i[i];
            end
        end
    end

    // --------------------------------------------------------------------
    // Diagonal Skew Register Generation
    // --------------------------------------------------------------------
    // Creates a staggered delay for a 2D Systolic Array:
    // Col 0: No delay
    // Col 1: 1 cycle delay
    // Col 2: 2 cycle delay
    // ...
    // Col N: N cycle delay
    generate
        for (genvar j = 0; j < BANK_NUM_W; j++) begin : gen_ifmap_skew_lanes

            if (j == 0) begin : gen_row_0
                // Column 0 never requires a skew delay
                assign ifmap_valid_o[0] = fc_mode_i ? (pop_fifo && l1_ifmap_mask_i[0]) : head_valid[0];
                assign ifmap_data_o[0]  = fc_mode_i ? fwft_data[0]                     : head_data[0];

            end else begin : gen_row_delayed
                // Columns 1 to N require shifting pipeline registers
                logic signed [INT_W-1:0] skew_data[j-1:0];
                logic                    skew_valid[j-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        // Flush skew registers during reset/reload or FC Mode (bypassed)
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        // Shift data down the pipeline delay line
                        skew_data[0]  <= head_data[j];
                        skew_valid[0] <= head_valid[j];
                        for (int k = 1; k < j; k++) begin
                            skew_data[k]  <= skew_data[k-1];
                            skew_valid[k] <= skew_valid[k-1];
                        end
                    end
                end

                // In FC mode, Columns > 0 are disabled completely
                assign ifmap_valid_o[j] = fc_mode_i ? 1'b0 : skew_valid[j-1];
                assign ifmap_data_o[j]  = fc_mode_i ? '0   : skew_data[j-1];
            end
        end
    endgenerate

endmodule : l1memory_ifmap_buffer

```

#### l1memory_weight_buffer.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: L1 Weight Buffer & Skew Engine.
 *               -移除了 head_stage 延迟，实现基准 0-Cycle 延迟，完美对齐 IFMap Buffer！
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_weight_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1memory_weight_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        fc_mode_i,
    input  logic                        skew_en_i,
    input  logic                        reload_i,
    input  logic                        pop_i,

    input  logic[L1_WEIGHT_WIDTH-1:0]  l1_weight_mask_i,

    input  logic                        l2_weight_valid_i,
    input  logic [L1_WEIGHT_WIDTH-1:0]  l2_weight_we_i,
    input  logic signed [INT_W-1:0]     l2_weight_data_i[L1_WEIGHT_WIDTH],

    output logic                        l1_weight_almost_full_o,
    output logic                        l1_weight_empty_o,

    output logic                        weight_valid_o[L1_WEIGHT_WIDTH],
    output logic signed[INT_W-1:0]     weight_data_o[L1_WEIGHT_WIDTH]
);

    localparam logic[$clog2(L1_WEIGHT_DEPTH):0] FIFO_UPPER_LINE = ($clog2(L1_WEIGHT_DEPTH)+1)'(L1_WEIGHT_DEPTH - 2);

    logic signed [INT_W-1:0]            mems [L1_WEIGHT_DEPTH][L1_WEIGHT_WIDTH];
    logic[L1_WEIGHT_AW-1:0] wr_ptr;
    logic[L1_WEIGHT_AW-1:0] rd_ptr;
    logic[L1_WEIGHT_AW:0]   fifo_cnt;

    logic push;
    logic pop;

    assign push = l2_weight_valid_i && (fifo_cnt < L1_WEIGHT_DEPTH);
    assign pop  = pop_i && !l1_weight_empty_o;

    assign l1_weight_empty_o       = (fifo_cnt == 0);
    assign l1_weight_almost_full_o = (fifo_cnt >= FIFO_UPPER_LINE);

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fifo_logic
        if (!rst_async_n_i) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            fifo_cnt <= '0;
        end else begin
            if (reload_i) begin
                rd_ptr   <= '0;
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[0][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr   <= 1'b1;
                    fifo_cnt <= 1'b1;
                end else begin
                    wr_ptr   <= '0;
                    fifo_cnt <= '0;
                end
            end else begin
                // 原有正常读写及 fifo_cnt 更新逻辑保持不变
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[wr_ptr][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr <= (wr_ptr == (L1_WEIGHT_DEPTH - 1)) ? '0 : wr_ptr + 1'b1;
                end

                if (pop) begin
                    rd_ptr <= (rd_ptr == (L1_WEIGHT_DEPTH - 1)) ? '0 : rd_ptr + 1'b1;
                end

                if (push && !pop) fifo_cnt <= fifo_cnt + 1'b1;
                else if (!push && pop) fifo_cnt <= fifo_cnt - 1'b1;
            end
        end
    end : fifo_logic

    logic signed [INT_W-1:0] fwft_data[L1_WEIGHT_WIDTH];
    always_comb begin
        for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr][i];
        end
    end

    // ====================================================================
    // PART 2: Skew Engine (Wavefront Generator)
    // ====================================================================
    generate
        for (genvar i = 0; i < L1_WEIGHT_WIDTH; i++) begin : gen_weight_skew_lanes
            wire signed[INT_W-1:0] fc_slice = l1_weight_mask_i[i] ? fwft_data[i] : '0;
            //[Bug Fix] 基于 FWFT 的 0 拍组合逻辑 Valid
            wire pop_valid = pop && l1_weight_mask_i[i];

            if (i == 0) begin : gen_row_0
                // Row 0 没有任何打拍，纯组合输出，与 IFMap FSM 完美对齐
                assign weight_valid_o[0] = fc_mode_i ? pop : pop_valid;
                assign weight_data_o[0]  = fc_slice;
            end else begin : gen_row_delayed
                logic signed[INT_W-1:0] sr_data [i-1:0];
                logic                    sr_valid[i-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        // 第一个 stage 直接从 0 拍的组合逻辑抓取数据
                        sr_data[0]  <= fc_slice;
                        sr_valid[0] <= pop_valid;
                        for (int k = 1; k < i; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end
                end

                assign weight_valid_o[i] = fc_mode_i ? pop : sr_valid[i-1];
                assign weight_data_o[i]  = fc_mode_i ? fc_slice : sr_data[i-1];
            end
        end
    endgenerate

endmodule : l1memory_weight_buffer
```

### L2 Memory

#### l2memory_bias_buffer.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-01 22:10:51
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_bias_buffer.sv
 */
`timescale 1ns/1ps
`include "def_memory.sv"
`include "def_basic.sv"

module l2memory_bias_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        bias_bank_sel_i, // 0: AGU->Ping, DMA->Pong

    // DMA 写入端：独立端口，与计算端掩码无关
    input  logic                        l2_bias_wr_en_i,
    input  logic [L2_BIAS_BANK_AW-1:0]  l2_bias_wr_bank_i,
    input  logic[L2_BIAS_AW-1:0]       l2_bias_wr_addr_i,
    input  logic signed[WORD_W-1:0]    l2_bias_wr_data_i,

    // AGU 读取端
    input  logic                        agu_bias_rd_en_i,
    input  logic[L2_BIAS_AW-1:0]       agu_bias_rd_addr_i,
    output logic signed [WORD_W-1:0]    l2_bias_data_vec_o[L2_BIAS_BANK]
);

    logic signed [WORD_W-1:0] ping_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];
    logic signed[WORD_W-1:0] pong_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];

    genvar b;
    generate
        for (b = 0; b < L2_BIAS_BANK; b++) begin : gen_bias_write
            always_ff @(posedge clk_i) begin
                if (l2_bias_wr_en_i && (l2_bias_wr_bank_i == (L2_BIAS_BANK_AW)'(b))) begin
                    if (bias_bank_sel_i == 1'b0) begin
                        pong_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end else begin
                        ping_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end
                end
            end
        end
    endgenerate

    always_comb begin
        for (int j = 0; j < L2_BIAS_BANK; j++) begin
            if (bias_bank_sel_i == 1'b0)
                l2_bias_data_vec_o[j] = ping_ram[j][agu_bias_rd_addr_i];
            else
                l2_bias_data_vec_o[j] = pong_ram[j][agu_bias_rd_addr_i];
        end
    end

endmodule : l2memory_bias_buffer
```

#### l2memory_ifmap_buffer.sv
```systemverilog
`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ifmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    input  logic                                ifmap_sel_i,
    input  logic[L2_IFMAP_BANK-1:0]            ifmap_col_mask_i, // 仅用于 Read 端的功耗隔离

    input  logic                                agu_ifmap_rd_en_i,
    input  logic [L2_IFMAP_AW-1:0]              agu_ifmap_addr_i,
    output logic                                l2_ifmap_valid_o,
    output logic[L2_IFMAP_BANK-1:0]            l2_ifmap_we_o,
    output logic signed [BYTE_W-1:0]            l2_ifmap_data_o[L2_IFMAP_BANK],

    input  logic                                dma_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wdata_i[L2_IFMAP_BANK]
);

    logic signed [BYTE_W-1:0] ram_a [L2_IFMAP_BANK][L2_IFMAP_DEPTH];
    logic signed[BYTE_W-1:0] ram_b [L2_IFMAP_BANK][L2_IFMAP_DEPTH];

    logic [L2_IFMAP_BANK-1:0] ram_a_we,    ram_b_we;
    logic [L2_IFMAP_BANK-1:0] ram_a_re,    ram_b_re;
    logic[L2_IFMAP_AW-1:0]   ram_a_waddr, ram_b_waddr;
    logic[L2_IFMAP_AW-1:0]   ram_a_raddr, ram_b_raddr;
    logic signed [BYTE_W-1:0] ram_a_din[L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_din[L2_IFMAP_BANK];

    always_comb begin
        if (ifmap_sel_i == 1'b0) begin
            // sel=0: Compute 读 A (带 Mask)，DMA 写 B (全开，无 Mask 解耦)
            ram_a_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_a_raddr = agu_ifmap_addr_i;
            ram_a_we    = '0;
            ram_a_waddr = '0;
            ram_a_din   = '{default: '0};

            ram_b_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0; // 全带宽写入
            ram_b_waddr = dma_addr_i;
            ram_b_din   = dma_wdata_i;
            ram_b_re    = '0;
            ram_b_raddr = '0;
        end else begin
            // sel=1: Compute 读 B (带 Mask)，DMA 写 A (全开，无 Mask 解耦)
            ram_b_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_b_raddr = agu_ifmap_addr_i;
            ram_b_we    = '0;
            ram_b_waddr = '0;
            ram_b_din   = '{default: '0};

            ram_a_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0; // 全带宽写入
            ram_a_waddr = dma_addr_i;
            ram_a_din   = dma_wdata_i;
            ram_a_re    = '0;
            ram_a_raddr = '0;
        end
    end

    generate
        for (genvar b = 0; b < L2_IFMAP_BANK; b++) begin : gen_physical_banks
            always_ff @(posedge clk_i) begin
                if (ram_a_we[b]) ram_a[b][ram_a_waddr] <= ram_a_din[b];
                if (ram_b_we[b]) ram_b[b][ram_b_waddr] <= ram_b_din[b];
            end
        end
    endgenerate

    logic sel_q;
    logic [L2_IFMAP_BANK-1:0] mask_q;
    logic signed [BYTE_W-1:0] ram_a_dout_q[L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_dout_q[L2_IFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            l2_ifmap_valid_o <= 1'b0;
            sel_q            <= 1'b0;
            mask_q           <= '0;
            for(int b=0; b<L2_IFMAP_BANK; b++) begin
                ram_a_dout_q[b] <= '0;
                ram_b_dout_q[b] <= '0;
            end
        end else begin
            l2_ifmap_valid_o <= agu_ifmap_rd_en_i;
            sel_q            <= ifmap_sel_i;
            mask_q           <= ifmap_col_mask_i; // 锁存掩码用于输出隔离

            for(int b=0; b<L2_IFMAP_BANK; b++) begin
                if (ram_a_re[b]) ram_a_dout_q[b] <= ram_a[b][ram_a_raddr];
                if (ram_b_re[b]) ram_b_dout_q[b] <= ram_b[b][ram_b_raddr];
            end
        end
    end

    assign l2_ifmap_we_o   = mask_q;
    // 输出端：如果 mask_q 为 0 的通道，内部读取逻辑不会使能，这里自然保持前值或默认0，达到隔离效果
    assign l2_ifmap_data_o = (sel_q == 1'b0) ? ram_a_dout_q : ram_b_dout_q;

endmodule : l2memory_ifmap_buffer
```

#### l2memory_ofmap_buffer.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 17:22:09
 * @LastEditTime: 2026-04-01 10:11:19
 * @LastEditors: Qiao Zhang
 * @Description: L2 Output Feature Map (OFMap) Normalization Scratchpad.
 *
 *               --- Architectural Intent ---
 *               This module serves as a 16x16 tile-sized temporary buffer.
 *               Its primary function is to "normalize" the output of the
 *               systolic array. While the array drains data in a specific
 *               reverse-sequential order (Row 15 -> Row 0), this buffer
 *               re-assembles the data into a standard 16x16 spatial block
 *               ready for downstream consumption (e.g., Max Pooling or DMA
 *               Store to DRAM).
 *
 *               --- Double-Buffering (Ping-Pong) Architecture ---
 *               To prevent the "drain" phase from stalling the next compute
 *               task, this module implements a Ping-Pong scheme (Tile A and
 *               Tile B). One cluster is assigned to the "Producer" (WB AGU)
 *               to capture the current result, while the other is assigned
 *               to the "Consumer" (Pooling/DMA) to export the previous result.
 *
 *               --- Capacity Details ---
 *               - Configuration: 16 Banks x 16 Words.
 *               - Total Capacity: 256 bytes per cluster (Fits exactly one 16x16 tile).
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_ofmap_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ofmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // ====================================================================
    // 1. Cluster Routing Control (From CSU Register File)
    // ====================================================================
    // Selection Bit:
    // 0: Producer writes to Tile A / Consumer reads from Tile B
    // 1: Producer writes to Tile B / Consumer reads from Tile A
    input  logic                                ofmap_pp_sel_i,

    // Per-channel column mask for the write-back phase (1: Active, 0: Isolate)
    input  logic [L2_OFMAP_BANK-1:0]            wb_col_mask_i,

    // ====================================================================
    // 2. Producer Interface: Write-Back AGU (Active Write)
    // ====================================================================
    // Synchronous write enable from the WB AGU
    input  logic                                agu_wb_wr_en_i,
    // 4-bit depth address (0-15) mapping to a specific row in the tile
    input  logic [L2_OFMAP_AW-1:0]              agu_wb_addr_i,
    // Parallel row vector data (16 x 8-bit)
    input  logic signed [BYTE_W-1:0]            agu_wb_data_i [L2_OFMAP_BANK],

    // ====================================================================
    // 3. Consumer Interface: Pooling / Task DMA (Active Read)
    // ====================================================================
    // Read enable from the downstream consumer (DMA or Pooling Unit)
    input  logic                                pool_dma_rd_en_i,
    // Row address for reading (0-15)
    input  logic [L2_OFMAP_AW-1:0]              pool_dma_rd_addr_i,
    // Parallel row vector data output with 1-cycle latency
    output logic signed [BYTE_W-1:0]            pool_dma_rd_data_o [L2_OFMAP_BANK]
);

    // ====================================================================
    // A. Physical Storage (Dual 16x16 Ping-Pong Clusters)
    // ====================================================================
    // Dimensions: [Bank_Index] [Word_Address]
    // Inferred as Single-Port or Pseudo-Dual Port SRAMs during synthesis.
    logic signed [BYTE_W-1:0] tile_a [L2_OFMAP_BANK][L2_OFMAP_DEPTH];
    logic signed [BYTE_W-1:0] tile_b [L2_OFMAP_BANK][L2_OFMAP_DEPTH];

    // ====================================================================
    // B. Producer Logic: Deterministic Write-Back
    // ====================================================================
    always_ff @(posedge clk_i) begin
        if (agu_wb_wr_en_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                // Fine-grained power optimization: Only flip bit-lines for active columns
                if (wb_col_mask_i[b]) begin
                    if (ofmap_pp_sel_i == 1'b0) begin
                        tile_a[b][agu_wb_addr_i] <= agu_wb_data_i[b];
                    end else begin
                        tile_b[b][agu_wb_addr_i] <= agu_wb_data_i[b];
                    end
                end
            end
        end
    end

    // ====================================================================
    // C. Consumer Logic: Synchronous Read-Out
    // ====================================================================
    // Registered read buffer to model 1-cycle SRAM access latency
    logic signed [BYTE_W-1:0] rd_data_q [L2_OFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                rd_data_q[b] <= '0;
            end
        end else if (pool_dma_rd_en_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                // Crossbar: If Producer is writing Tile A, Consumer reads from Tile B.
                // This ensures data isolation between the compute core and the bus.
                if (ofmap_pp_sel_i == 1'b0) begin
                    rd_data_q[b] <= tile_b[b][pool_dma_rd_addr_i];
                end else begin
                    rd_data_q[b] <= tile_a[b][pool_dma_rd_addr_i];
                end
            end
        end
    end

    // Direct output from the read-access register
    assign pool_dma_rd_data_o = rd_data_q;

endmodule : l2memory_ofmap_buffer
```

#### l2memory_weight_buffer.sv
```systemverilog

/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 15:24:10
 * @LastEditTime: 2026-04-03 12:40:37
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_weight_buffer.sv
 */
/**
 * @Author: Qiao Zhang
 * @Description:
 *   L2 Weight Buffer.
 *   - 增加 X 态防抖兜底，严格控制读写互斥。
 */
`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_weight_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    input  logic                                pingpong_sel_i,
    input  logic[L2_WEIGHT_BANK-1:0]           row_mask_i,

    input  logic                                dma_wgt_valid_i,
    input  logic[L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_data_i[L2_WEIGHT_BANK],

    input  logic                                agu_wgt_rd_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             agu_wgt_addr_i,

    output logic                                l2_weight_valid_o,
    output logic[L2_WEIGHT_BANK-1:0]           l2_weight_we_o,
    output logic signed [BYTE_W-1:0]            l2_weight_data_o[L2_WEIGHT_BANK]
);

    logic signed [BYTE_W-1:0] ping_ram[L2_WEIGHT_BANK][L2_WEIGHT_DEPTH];
    logic signed[BYTE_W-1:0] pong_ram [L2_WEIGHT_BANK][L2_WEIGHT_DEPTH];

    // ====================================================================
    // B. Write Path Logic: (DMA 加载端)
    // ====================================================================
    always_ff @(posedge clk_i) begin : write_logic
        if (dma_wgt_valid_i) begin
            for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                // 使用标准 == (可综合)
                // 仿真逻辑：如果 sel 为 X 或 0，均进入 else 分支写入 pong_ram
                if (pingpong_sel_i == 1'b1) begin
                    ping_ram[b][dma_wgt_addr_i] <= dma_wgt_data_i[b];
                end else begin
                    pong_ram[b][dma_wgt_addr_i] <= dma_wgt_data_i[b];
                end
            end
        end
    end : write_logic

    // ====================================================================
    // C. Read Path Logic: (AGU 计算读取端)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : read_logic
        if (!rst_async_n_i) begin
            l2_weight_valid_o <= 1'b0;
            l2_weight_we_o    <= '0;
            for (int b = 0; b < L2_WEIGHT_BANK; b++) l2_weight_data_o[b] <= '0;
        end else begin
            l2_weight_valid_o <= agu_wgt_rd_en_i;
            if (agu_wgt_rd_en_i) begin
                l2_weight_we_o <= row_mask_i;
                for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                    if (row_mask_i[b]) begin
                        // 逻辑需与写路径严格对称：DMA写Ping时，计算读Pong
                        if (pingpong_sel_i == 1'b1)
                            l2_weight_data_o[b] <= pong_ram[b][agu_wgt_addr_i];
                        else
                            l2_weight_data_o[b] <= ping_ram[b][agu_wgt_addr_i];
                    end else begin
                        l2_weight_data_o[b] <= '0;
                    end
                end
            end else begin
                l2_weight_we_o <= '0;
            end
        end
    end : read_logic

endmodule : l2memory_weight_buffer


```

## CSU
### CSU TOP

/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01
 * @Description: CSU Top-Level Integration (Pure Logic Engine).
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_csu.sv"

module csu_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // ====================================================================
    // 1. CPU 总线接口 (Register Access)
    // ====================================================================
    input  logic                                cpu_we_i,
    input  logic [6:0]                          cpu_addr_i,
    input  logic [31:0]                         cpu_wdata_i,
    output logic [31:0]                         cpu_rdata_o,

    // ====================================================================
    //  Parameter Interface
    // ====================================================================
    output logic [KERNEL_WIDTH-1:0]             kernel_w_o,
    output logic [KERNEL_WIDTH-1:0]             kernel_h_o,
    output logic                                is_multi_ic_o,

    // ====================================================================
    // 2. 计算核心接口 (To Compute Top)
    // ====================================================================
    output logic                                compute_preload_o,
    output logic                                compute_drain_o,
    output logic                                fc_mode_o,
    output logic [BYTE_W-1:0]                   shift_num_o,

    input  logic                                compute_win_done_i,
    input  logic                                compute_final_valid_i,
    input  logic signed [BYTE_W-1:0]            compute_final_data_i [BANK_NUM_W],

    // ====================================================================
    // 3. L2 IFMAP 存储接口 (To memory_top.l2_ifmap)
    // ====================================================================
    output logic                                csu_l2_ifmap_rd_en_o,
    output logic [L2_IFMAP_AW-1:0]              csu_l2_ifmap_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            l2_ifmap_data_i [L2_IFMAP_BANK],
    output logic                                csu_ifmap_sel_o,      // Ping-pong sel
    output logic [L2_IFMAP_BANK-1:0]            csu_ifmap_col_mask_o,

    // ====================================================================
    // 4. L2 WEIGHT 存储接口 (To memory_top.l2_weight)
    // ====================================================================
    output logic                                csu_l2_wgt_rd_en_o,
    output logic [L2_WEIGHT_AW-1:0]             csu_l2_wgt_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            l2_wgt_data_i [L2_WEIGHT_BANK],
    output logic                                csu_wgt_sel_o,
    output logic [L2_WEIGHT_BANK-1:0]           csu_wgt_row_mask_o,

    // ====================================================================
    // 5. L2 BIAS 存储接口 (To memory_top.l2_bias)
    // ====================================================================
    output logic                                csu_l2_bias_rd_en_o,
    output logic [L2_BIAS_AW-1:0]               csu_l2_bias_rd_addr_o,
    output logic                                csu_bias_sel_o  ,
    input  logic signed [ACC_W-1:0]             l2_bias_data_i [L2_BIAS_BANK],

    // ====================================================================
    // 6. L2 OFMAP (Scratchpad) 存储接口 (To memory_top.l2_ofmap)
    // ====================================================================
    // 写路径 (AGU -> Buffer)
    output logic                                csu_ofmap_pp_sel_o,
    output logic [BANK_NUM_W-1:0]               csu_wb_col_mask_o,
    output logic                                csu_ofmap_wr_en_o,
    output logic [3:0]                          csu_ofmap_wr_addr_o,
    output logic signed [BYTE_W-1:0]            csu_ofmap_wr_data_o [BANK_NUM_W],
    // 读路径 (Buffer -> Pool/Ext)
    output logic                                csu_ofmap_rd_en_o,
    output logic [3:0]                          csu_ofmap_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            ofmap_rd_data_i [BANK_NUM_W],

    // ====================================================================
    // 7. 系统 DMA 写回接口 (To External AXI/DMA)
    // ====================================================================
    input  logic                                dma_ext_ready_i,
    output logic                                dma_ext_valid_o,
    output logic [WORD_W-1:0]                   dma_ext_addr_o,
    output logic signed [BYTE_W-1:0]            dma_ext_wdata_o [BANK_NUM_W],

    // ====================================================================
    // 8. L1 Memory 握手接口
    // ====================================================================
    output logic                                l1_ifmap_pop_o, l1_ifmap_reload_o,
    input  logic                                l1_ifmap_empty_i, l1_ifmap_full_i,
    input  logic                                conv_row_has_fed_i, conv_win_has_fed_i,
    output logic [HALFWORD_W-1:0]               csu_l1_ifmap_mask_o,

    output logic                                l1_wgt_pop_o, l1_wgt_reload_o,
    input  logic                                l1_wgt_empty_i, l1_wgt_almost_full_i,

    output logic                                l1_bias_pop_o,
    input  logic                                l1_bias_empty_i, l1_bias_full_i,

    output logic                                irq_o
);

    // ====================================================================
    // A. 内部逻辑信号显式声明
    // ====================================================================
    csu_cfg_t cfg;
    logic     start_pulse, update_active;
    logic     hw_busy, tile_done_pulse, layer_done_pulse;
    logic[15:0] compute_cnt_q, tile_cnt_q, ic_cnt_q;
    logic       regfile_switch_en;

    // AGU 状态信号
    logic agu_ifmap_switch_ready, agu_wgt_switch_ready;
    logic agu_ifmap_done, agu_wgt_done, bias_fetch_done;
    logic ctrl_switch_pulse;
    logic ic_fetch_done_ifmap, ic_fetch_done_wgt; // 内部计数

    // 写回流水线控制信号
    logic wb_to_buf_start, wb_to_buf_done;
    logic pool_start, pool_done, pool_to_ext_req;
    logic pool_valid_w;
    logic [3:0] pool_oc_idx;
    logic signed [BYTE_W-1:0] pool_out_data_w [8];

    logic ext_start, ext_done;
    logic [3:0] wb_buf_addr;
    logic       wb_buf_en;

    logic pool_rd_en, pool_wr_en; // 内部 Pooling 状态使用的使能
    logic [3:0] pool_buf_rd_addr;
    logic       l1_bias_push_w;

    logic internal_row_start;
    logic agu_start;
    logic pool_odd_toggle;
    logic pool_is_odd_row;


    logic update_active_q;

    // 新增一个专门给 L1 阵列的掩码信号
    logic [15:0] auto_l1_col_mask;

    // 根据有效输出宽度，自动生成 0 拍延迟的温度计码 (Thermometer Code)
    always_comb begin
        auto_l1_col_mask = '0;
        for (int i = 0; i < 16; i++) begin
            if (16'(i) < (cfg.activate_col  << 1 )) begin// must times 2 to restore the systolic array activate col
                auto_l1_col_mask[i] = 1'b1;
            end
        end
    end

    assign      csu_l1_ifmap_mask_o = auto_l1_col_mask;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) update_active_q <= 1'b0;
        else update_active_q <= update_active;
    end

    // 此时 cfg 已经更新完毕，安全抓取 gctrl[0]
    assign start_pulse = update_active_q && cfg.gctrl[0];

    assign fc_mode_o   = cfg.gctrl[1];
    assign shift_num_o = 8'd8;

    // 对存储侧的配置透传
    assign csu_ifmap_sel_o      = cfg.ifmap_sel[0];
    assign csu_ifmap_col_mask_o = cfg.col_mask;
    assign csu_wgt_sel_o        = cfg.ifmap_sel[1];
    assign csu_wgt_row_mask_o   = cfg.row_mask;
    assign csu_bias_sel_o       = cfg.bias_sel;
    assign csu_ofmap_pp_sel_o   = pool_odd_toggle;
    assign csu_wb_col_mask_o    = cfg.col_mask[15:0];
    assign kernel_w_o           = cfg.k_w[KERNEL_WIDTH-1:0];
    assign kernel_h_o           = cfg.k_h[KERNEL_WIDTH-1:0];
    assign is_multi_ic_o        = cfg.gctrl[3];

    // ====================================================================
    // C. AGU 搬运工实例化
    // ====================================================================
    csu_agu_ifmap u_agu_ifmap (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .start_pulse_i(agu_start),
        .ifmap_base_addr_i(cfg.ifmap_base[L2_IFMAP_AW-1:0]),
        .k_h_i(cfg.k_h),
        .fc_len_i(cfg.fc_len),
        .fc_mode_i(cfg.gctrl[1]),
        .ic_num_i(cfg.ic_num),
        .is_multi_ic_i(cfg.gctrl[3]),
        .l1_ifmap_full_i(l1_ifmap_full_i),
        .ctrl_switch_pulse_i(ctrl_switch_pulse),
        .agu_switch_ready_o(agu_ifmap_switch_ready),
        .ic_fetch_done_o(ic_fetch_done_ifmap),
        .agu_ifmap_done_o(agu_ifmap_done),
        .l2_ifmap_rd_en_o(csu_l2_ifmap_rd_en_o),
        .l2_ifmap_addr_o(csu_l2_ifmap_rd_addr_o),
        .compute_cnt_i(compute_cnt_q)
    );

    csu_agu_weight u_agu_wgt (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .start_pulse_i(agu_start),
        .is_multi_ic_i(cfg.gctrl[3]),
        .wgt_base_addr_i(cfg.wgt_base[L2_WEIGHT_AW-1:0]),
        .win_fetch_len_i(cfg.win_fetch_len[15:0]),
        .ic_num_i(cfg.ic_num),
        .ctrl_switch_pulse_i(ctrl_switch_pulse),
        .l1_wgt_almost_full_i(l1_wgt_almost_full_i),
        .ic_fetch_done_o(ic_fetch_done_wgt),
        .agu_switch_ready_o(agu_wgt_switch_ready),
        .agu_wgt_done_o(agu_wgt_done),
        .l2_wgt_rd_en_o(csu_l2_wgt_rd_en_o),
        .l2_wgt_addr_o(csu_l2_wgt_rd_addr_o)
    );

    csu_agu_bias u_agu_bias (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .reg_bias_base_addr_i(cfg.bias_base[L2_BIAS_AW-1:0]),
        .bias_fetch_start_i(agu_start),
        .bias_fetch_done_o(bias_fetch_done),
        .agu_l2_bias_rd_en_o(csu_l2_bias_rd_en_o),
        .agu_l2_bias_rd_addr_o(csu_l2_bias_rd_addr_o),
        .agu_l1_bias_push_o(l1_bias_push_w),
        .l1_bias_full_i(l1_bias_full_i)
    );

    // ====================================================================
    // D. 核心大脑 (FSM)
    // ====================================================================
    csu_l1_sync_ctrl u_fsm (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .start_pulse_i(start_pulse),
        .fc_mode_i(cfg.gctrl[1]),
        .fc_cycles_num_i(cfg.fc_len),
        .kernel_w_i(cfg.k_w[2:0]),
        .kernel_h_i(cfg.k_h[2:0]),
        .is_multi_input_channels_i(cfg.gctrl[3]),
        .conv_multi_win_num_i(cfg.ic_num[7:0]),
        .is_last_layer_compute_i(compute_cnt_q == cfg.compute_num - 1'b1),
        .agu_switch_ready_i(agu_ifmap_switch_ready && agu_wgt_switch_ready),
        .ctrl_switch_pulse_o(ctrl_switch_pulse),
        .reg_switch_en_o(regfile_switch_en),
        .l1_bias_empty_i(l1_bias_empty_i),
        .l1_bias_full_i(l1_bias_full_i),
        .l1_bias_pop_o(l1_bias_pop_o),
        .l1_weight_empty_i(l1_wgt_empty_i),
        .l1_weight_pop_o(l1_wgt_pop_o),
        .l1_weight_reload_o(l1_wgt_reload_o),
        .l1_ifmap_empty_i(l1_ifmap_empty_i),
        .l1_ifmap_pop_o(l1_ifmap_pop_o),
        .l1_ifmap_reload_o(l1_ifmap_reload_o),
        .conv_row_has_fed_i(conv_row_has_fed_i),
        .conv_win_has_fed_i(conv_win_has_fed_i),
        .compute_preload_o(compute_preload_o),
        .compute_drain_o(compute_drain_o),
        .compute_win_done_o(),
        .compute_wb_start_o(wb_to_buf_start),
        .compute_wb_done_i(wb_to_buf_done),
        .busy_o(hw_busy)
    );

    // ====================================================================
    // E. 写回三阶段流水线逻辑
    // ====================================================================

    // [Stage 1] SA -> L2 Buffer
    csu_wb_agu_to_buf u_wb_to_buf (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .start_pulse_i(wb_to_buf_start),
        .tile_h_i(cfg.tile_h[3:0]),
        .final_valid_i(compute_final_valid_i),
        .buf_wr_en_o(csu_ofmap_wr_en_o),
        .buf_addr_o(csu_ofmap_wr_addr_o),
        .agu_buf_done_o(wb_to_buf_done)
    );
    assign csu_ofmap_wr_data_o = compute_final_data_i;


    // [Stage 2] Pooling Process
    csu_pooling_unit u_pool (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .pool_start_i(wb_to_buf_done && cfg.gctrl[4]),
        .is_odd_row_i(pool_is_odd_row),
        .pool_type_i(cfg.gctrl[6]),
        .activate_row_i(cfg.activate_row),
        .activate_col_i(cfg.activate_col),
        .buf_rd_en_o(pool_rd_en),
        .buf_rd_addr_o(pool_buf_rd_addr),
        .buf_rd_data_i(ofmap_rd_data_i),
        .pool_to_ext_req_o(pool_to_ext_req),
        .pool_out_valid_o(pool_valid_w),
        .pool_out_data_o(pool_out_data_w),
        .pool_out_oc_idx_o(pool_oc_idx),
        .pool_done_o(pool_done)
    );


    // [Stage 3] DRAM Export
    assign ext_start = cfg.gctrl[4] ? pool_to_ext_req : wb_to_buf_done;
    // [修复]：移除危险的 [3:0] 截断。16 会被截断为 0 导致 DMA 罢工。直接使用 5'() 强转。
    logic [4:0] ext_burst_len;
    // 如果开启池化，每次只 Export 1 行；如果未开启，一次性 Export 整个 activate_row
    assign ext_burst_len = cfg.gctrl[4] ? 5'd1 :
                           (cfg.activate_row == 0 ? 5'd16 : 5'(cfg.activate_row));

    logic ext_buf_rd_en;
    logic [3:0] ext_rd_addr;

    csu_wb_agu_to_ext u_wb_ext (
        .clk_i            (clk_i),
        .rst_async_n_i    (rst_async_n_i),
        .task_start_i     (start_pulse),     // 接入全局 Task Start 脉冲
        .burst_req_i      (ext_start),       // 接入发起请求的脉冲
        .burst_len_i      (ext_burst_len),   // 动态长度
        .wb_ext_saddr_i   (cfg.wb_ext_saddr),
        .wb_ext_lstride_i (cfg.wb_ext_lstride),
        .dma_ready_i      (dma_ext_ready_i),
        .dma_valid_o      (dma_ext_valid_o),
        .dma_addr_o       (dma_ext_addr_o),
        .buf_rd_en_o      (ext_buf_rd_en),
        .buf_rd_addr_o    (ext_rd_addr),
        .agu_ext_done_o   (ext_done)
    );

    // OFMap Buffer 读选择逻辑 (Pool 占先)
    assign csu_ofmap_rd_en_o   = pool_rd_en || ext_buf_rd_en;
    assign csu_ofmap_rd_addr_o = pool_rd_en ? pool_buf_rd_addr : ext_rd_addr;

    // ====================================================================
    // G. 写回流水线全追踪与硬件全局忙碌锁 (Export Tracker)
    // ====================================================================
    logic [15:0] ext_cnt_q;
    logic [15:0] expected_ext_num;
    logic        all_ext_done;
    logic        ext_busy_q;

    // 预期的 ext_done 脉冲数量。开启池化时为 compute_num 的一半
    assign expected_ext_num = cfg.gctrl[4] ? {1'b0, cfg.compute_num[15:1]} : cfg.compute_num;

    // 【彻底剥离 pool_done 的 Hack 逻辑，使用纯净的 ext_done 计数】
    assign all_ext_done = (expected_ext_num == 0) ? pool_done :
                          (ext_done && (ext_cnt_q == expected_ext_num - 1'b1));

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            ext_cnt_q  <= '0;
            ext_busy_q <= 1'b0;
        end else begin
            if (start_pulse) begin
                ext_cnt_q  <= '0;
                ext_busy_q <= 1'b1;
            end else if (all_ext_done) begin
                ext_busy_q <= 1'b0;
            end else if (ext_done) begin
                ext_cnt_q <= ext_cnt_q + 1'b1;
            end
        end
    end

    // ====================================================================
    // F. 任务追踪与中断控制 (修复版)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            compute_cnt_q <= '0; tile_cnt_q <= '0; ic_cnt_q <= '0;
            layer_done_pulse <= 1'b0; tile_done_pulse <= 1'b0;
        end else begin
            layer_done_pulse <= 1'b0; tile_done_pulse <= 1'b0;
            if (start_pulse) begin
                compute_cnt_q <= '0; ic_cnt_q <= '0;
                if (tile_cnt_q >= cfg.tile_num) tile_cnt_q <= '0;
            end else begin
                // 1. 仅管理内部计算层面的行推进 (Compute Pipeline)
                if (wb_to_buf_done) begin
                    if (compute_cnt_q == cfg.compute_num - 1'b1) begin
                        compute_cnt_q <= '0; // 越界保护
                    end else begin
                        compute_cnt_q <= compute_cnt_q + 1'b1;
                    end
                end

                // 2. [修复] 中断触发移至最后阶段：必须等待数据完全输出 (Export Pipeline)
                if (all_ext_done) begin
                    tile_done_pulse <= 1'b1;
                    if (tile_cnt_q == cfg.tile_num - 1'b1) layer_done_pulse <= 1'b1;
                    tile_cnt_q <= tile_cnt_q + 1'b1;
                end

                if (ctrl_switch_pulse) ic_cnt_q <= ic_cnt_q + 1'b1;
            end
        end
    end

    // ====================================================================
    // [修复新增 1] AGU 自动连发引擎 (Auto-Looping Pulse)
    // ====================================================================

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) internal_row_start <= 1'b0;
        // 当前行写回完毕，且还未到达 Tile 规定的计算总行数时，产生连发脉冲唤醒 AGU
        else if (wb_to_buf_done && compute_cnt_q < cfg.compute_num - 1'b1)
            internal_row_start <= 1'b1;
        else
            internal_row_start <= 1'b0;
    end

    assign agu_start = start_pulse | internal_row_start;

    // ====================================================================
    // [修复新增 2] 绝对安全的 Pooling 奇偶拨动开关 (脱离计数值依赖)
    // ====================================================================

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) pool_odd_toggle <= 1'b0;
        else if (wb_to_buf_done) pool_odd_toggle <= ~pool_odd_toggle;
    end
    // 因为它是延后一拍拨动，此时恰好完美对应刚算完的那一行的极性

    assign pool_is_odd_row = ~pool_odd_toggle;

    // ====================================================================
    // G. 动态写回多路选择器 (Dynamic WB MUX)
    // ====================================================================
    // 根据当前是否处于 Pooling 模式，以及配置的 `activate_col` 参数动态拼装总线数据
    always_comb begin
        // 1. 初始化兜底，将总线全部置零，避免任意情况下出现 X 态导致综合/仿真问题
        for (int i = 0; i < BANK_NUM_W; i++) begin
            dma_ext_wdata_o[i] = '0;
        end

        // 2. 动态路由映射
        if (cfg.gctrl[4]) begin
            // POOL_EN = 1: 走池化分支
            // cfg.activate_col 代表的是【池化后】需要写回的有效列数（最大为8）
            for (int i = 0; i < 8; i++) begin
                if (i < (32)'(cfg.activate_col))
                    dma_ext_wdata_o[i] = pool_out_data_w[i];
            end
        end else begin
            // POOL_EN = 0: 走直通分支
            // cfg.activate_col 代表的是【无池化】需要写回的有效列数（最大为16）
            for (int i = 0; i < 16; i++) begin
                if (i < (32)'(cfg.activate_col))
                    dma_ext_wdata_o[i] = ofmap_rd_data_i[i];
            end
        end
    end

    assign irq_o = tile_done_pulse | layer_done_pulse;

    // ====================================================================
    // B. 中枢：影子寄存器组
    // ====================================================================
    csu_regfile u_regfile (
        .clk_i(clk_i),
        .rst_async_n_i(rst_async_n_i),
        .cpu_we_i(cpu_we_i),
        .cpu_addr_i(cpu_addr_i),
        .cpu_wdata_i(cpu_wdata_i),
        .cpu_rdata_o(cpu_rdata_o),
        .task_switch_en_i(regfile_switch_en),
        .hw_busy_i(hw_busy | ext_busy_q),
        .hw_tile_cnt_i(tile_cnt_q),
        .hw_compute_cnt_i(compute_cnt_q),
        .hw_ic_cnt_i(ic_cnt_q),
        .hw_tile_done_i(tile_done_pulse),
        .hw_layer_done_i(layer_done_pulse),
        .update_active_o(update_active),
        .active_cfg_o(cfg)
    );

endmodule : csu_top

```
### agu_l2
#### csu_agu_bias.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:47
 * @LastEditTime: 2026-04-01 21:33:43
 * @LastEditors: Qiao Zhang
 * @Description:  CSU Bias Address Generation Unit (AGU).
 *               - MATCHES SHIFT REGISTER INJECTION: Vector fetches exactly ONCE per tile.
 *               - The 16 elements are loaded in parallel and shifted serially inside Compute Top.
 * @FilePath: /thesis/hardware/rtl/csu/agu_l2/csu_agu_bias.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_bias (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic[L2_BIAS_AW-1:0]        reg_bias_base_addr_i,
    input  logic                        bias_fetch_start_i,
    output logic                        bias_fetch_done_o,

    output logic                        agu_l2_bias_rd_en_o,
    output logic [L2_BIAS_AW-1:0]       agu_l2_bias_rd_addr_o,

    output logic                        agu_l1_bias_push_o,
    input  logic                        l1_bias_full_i
);

    typedef enum logic {
        IDLE,   // Waiting for the fetch trigger
        FETCH   // Atomic single-vector fetch
    } state_t;

    state_t state_q, state_d;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) state_q <= IDLE;
        else                state_q <= state_d;
    end

    always_comb begin
        state_d             = state_q;
        bias_fetch_done_o   = 1'b0;

        case (state_q)
            IDLE: begin
                if (bias_fetch_start_i) state_d = FETCH;
            end
            FETCH: begin
                // Since Compute_top parallel loads and shifts internally,
                // we ONLY need to push ONE dense vector per Tile Task!
                if (!l1_bias_full_i) begin
                    state_d           = IDLE;
                    bias_fetch_done_o = 1'b1;
                end
            end
            default: state_d = IDLE;
        endcase
    end

    // Only active during FETCH and when FIFO can accept data
    assign agu_l2_bias_rd_en_o   = (state_q == FETCH) && !l1_bias_full_i;
    // Base address ONLY (No counter needed!)
    assign agu_l2_bias_rd_addr_o = reg_bias_base_addr_i;
    assign agu_l1_bias_push_o    = agu_l2_bias_rd_en_o;

endmodule : csu_agu_bias
```

#### csu_agu_ifmap.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:03
 * @LastEditTime: 2026-04-02 19:18:50
 * @LastEditors: Qiao Zhang
 * @Description: Barrier-Aware IFMap Address Generation Unit (AGU).
 *
 *               --- Architectural Role ---
 *               The IFMap AGU is a specialized DMA engine responsible for streaming
 *               Input Feature Map (IFMap) rows from L2 Central Memory to the L1
 *               IFMap Buffer. It operates as part of the Decoupled Access-Execute
 *               (DAE) framework, ensuring that data is available just-in-time
 *               for the systolic array.
 *
 *               --- Operational Logic ---
 *               1. Linear Fetching: Assumes the compiler has pre-aligned IFMap
 *                  data in L2 such that spatial rows within an Input Channel (IC)
 *                  are stored contiguously (Addr + 1).
 *               2. Flow Control: Directly monitors the L1 Buffer's 'full' status
 *                  to prevent FIFO overflow and data loss.
 *               3. IC Barrier Synchronization: In 3D convolutions (Multi-IC), the
 *                  AGU pauses at the end of each IC window. It waits for the
 *                  Top-Level FSM to signal a 'SWITCH' before pre-fetching the
 *                  next channel's data.
 * @FilePath: /thesis/hardware/rtl/csu/csu_agu_iomap.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_ifmap (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From Shadow Registers / RegFile)
    // ====================================================================
    input  logic                        start_pulse_i,      // Global task trigger
    input  logic [L2_IFMAP_AW-1:0]      ifmap_base_addr_i,  // Starting L2 address for this Tile
    input  logic [WORD_W-1:0]           fc_len_i,           // full connect fetch length
    input  logic                        fc_mode_i,          // fc mode/ conv mode
    input  logic [BYTE_W-1:0]           k_h_i,              // Rows to fetch per IC (usually Kernel Height)
    input  logic [HALFWORD_W-1:0]       ic_num_i,           // Total input channels to process
    input  logic                        is_multi_ic_i,      // 1: 3D Convolution; 0: 2D Convolution/FC

    // ====================================================================
    // 2. Synchronization & Flow Control (Handshake with Top FSM)
    // ====================================================================
    // Backpressure from L1 IFMap FIFO: Prevents L2-to-L1 overruns
    input  logic                        l1_ifmap_full_i,
    // Barrier Release: Top FSM signal to advance to the next Input Channel
    input  logic                        ctrl_switch_pulse_i,

    // Status: AGU has reached the IC barrier and is ready for the next phase
    output logic                        agu_switch_ready_o,
    // Pulse: Current IC window fetching is complete
    output logic                        ic_fetch_done_o,
    // Pulse: All data for the entire Tile has been successfully fetched
    output logic                        agu_ifmap_done_o,

    // ====================================================================
    // 3. Producer Interface (L2 IOMap Buffer Request)
    // ====================================================================
    output logic                        l2_ifmap_rd_en_o,
    output logic [L2_IFMAP_AW-1:0]      l2_ifmap_addr_o,

    input  logic [HALFWORD_W-1:0]       compute_cnt_i
);

    // FSM State Definition
    typedef enum logic [1:0] {
        IDLE        = 2'd0, // Waiting for start_pulse
        FETCH_WIN   = 2'd1, // Actively streaming rows for the current IC
        WAIT_SWITCH = 2'd2  // Barrier: Waiting for Top FSM to synchronize IC switch
    } agu_state_t;

    agu_state_t              state_q, state_d;

    logic [WORD_W-1:0]       win_cnt;      // Counter for rows fetched within current IC
    logic [WORD_W-1:0]       target_len;   // heterogeneous(fc/conv) mode target fetch length
    logic [HALFWORD_W-1:0]   ic_cnt;       // Counter for total ICs processed
    logic [L2_IFMAP_AW-1:0]  current_addr; // Incremental L2 memory pointer
    logic [L2_IFMAP_AW-1:0]  start_addr;   // Dynamic start address

    always_comb begin
        if (fc_mode_i) begin
            target_len = fc_len_i;
            start_addr = ifmap_base_addr_i;
        end else if (is_multi_ic_i) begin
            target_len = WORD_W'(k_h_i);
            start_addr = ifmap_base_addr_i;
        end else begin
            if (compute_cnt_i == 0) begin
                target_len = WORD_W'(k_h_i);
                start_addr = ifmap_base_addr_i;
            end else begin
                // Backtracking 触发
                target_len = 1;
                start_addr = ifmap_base_addr_i + L2_IFMAP_AW'(k_h_i) + L2_IFMAP_AW'(compute_cnt_i) - L2_IFMAP_AW'(1);
            end
        end
    end

    // --------------------------------------------------------------------
    // Data Path - Sequential Logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q      <= IDLE;
            win_cnt      <= '0;
            ic_cnt       <= '0;
            current_addr <= '0;
        end else begin
            state_q <= state_d;

            if (start_pulse_i) begin
                // Atomic initialization of memory pointer and counters
                current_addr <= start_addr;
                win_cnt      <= '0;
                ic_cnt       <= '0;
            end else begin
                // Increment address and local row counter on successful L2 read
                if (l2_ifmap_rd_en_o) begin
                    current_addr <= current_addr + 1'b1;
                    win_cnt      <= win_cnt + 1'b1;
                end

                // Reset row counter and increment channel counter on barrier release
                if (state_q == WAIT_SWITCH && ctrl_switch_pulse_i) begin
                    win_cnt <= '0;
                    ic_cnt  <= ic_cnt + 1'b1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Control Path - Combinational Logic
    // --------------------------------------------------------------------
    always_comb begin
        // Default assignments to prevent inferred latches
        state_d            = state_q;
        l2_ifmap_rd_en_o   = 1'b0;
        agu_switch_ready_o = 1'b0;
        agu_ifmap_done_o   = 1'b0;
        ic_fetch_done_o    = 1'b0;

        case (state_q)
            IDLE: begin
                if (start_pulse_i) state_d = FETCH_WIN;
            end

            FETCH_WIN: begin
                // Flow Control: Issue L2 read only if L1 Buffer can accept data
                if (!l1_ifmap_full_i) begin
                    l2_ifmap_rd_en_o = 1'b1;
                end

                // Boundary Condition: Check if the current IC window is complete
                if ((win_cnt == target_len - 1'b1) && !l1_ifmap_full_i) begin
                    ic_fetch_done_o = 1'b1; // Signal end of current IC

                    // Final Task Completion Check
                    if (!is_multi_ic_i || (ic_cnt == ic_num_i - 1'b1)) begin
                        agu_ifmap_done_o = 1'b1;
                        state_d          = IDLE;
                    end else begin
                        // Hit IC barrier, wait for Top FSM synchronization
                        state_d = WAIT_SWITCH;
                    end
                end
            end

            WAIT_SWITCH: begin
                // Signal to Top FSM that AGU is stalled at the IC boundary
                agu_switch_ready_o = 1'b1;

                // Transition back to FETCH once Top FSM pulses the release signal
                if (ctrl_switch_pulse_i) begin
                    state_d = FETCH_WIN;
                end
            end

            default: state_d = IDLE;
        endcase
    end

    // Continuous L2 Address Mapping
    assign l2_ifmap_addr_o = current_addr;

endmodule : csu_agu_ifmap

```

#### csu_agu_weight.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:35
 * @LastEditTime: 2026-03-31 21:32:47
 * @LastEditors: Qiao Zhang
 * @Description: Barrier-Aware Weight Address Generation Unit (AGU).
 *
 *               --- Architectural Intent ---
 *               The Weight AGU is a specialized DMA controller responsible for
 *               streaming kernel weights from L2 Memory to the L1 Weight Buffer.
 *               It operates under a Decoupled Access-Execute (DAE) framework,
 *               using a "Barrier" mechanism to synchronize across Input Channel (IC)
 *               boundaries in 3D convolutions.
 *
 *               --- Key Features ---
 *               1. IC Boundary Barrier: Prevents the AGU from over-fetching weights
 *                  for the next channel until the Top FSM confirms the hardware
 *                  is ready (via 'ctrl_switch_pulse_i').
 *               2. Flow Control: Respects L1 Buffer backpressure ('almost_full')
 *                  to prevent FIFO overflow.
 *               3. Linear Addressing: Generates continuous L2 addresses for
 *                  efficient SRAM bursting.
 * @FilePath: /thesis/hardware/rtl/csu/csu_agu_weight.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_weight (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From Shadow Registers / RegFile)
    // ====================================================================
    input  logic                        start_pulse_i,      // Global task trigger
    input  logic                        is_multi_ic_i,      // 1: 3D Conv (Multi-IC); 0: 2D Conv/FC
    input  logic [L2_WEIGHT_AW-1:0]     wgt_base_addr_i,    // Starting address in L2 Weight Memory
    input  logic [HALFWORD_W-1:0]       win_fetch_len_i,    // Elements per IC (e.g., K*K)
    input  logic [HALFWORD_W-1:0]       ic_num_i,           // Total number of input channels

    // ====================================================================
    // 2. Synchronization & Flow Control (Handshake with Top FSM)
    // ====================================================================
    // Synchronous barrier release: Triggered by Top FSM to start next IC fetch
    input  logic                        ctrl_switch_pulse_i,
    // Backpressure from L1 Weight FIFO: High indicates L1 is nearing capacity
    input  logic                        l1_wgt_almost_full_i,

    // ====================================================================
    // 3. Producer Interface (L2 Weight Buffer Request)
    // ====================================================================
    output logic                        l2_wgt_rd_en_o,
    output logic [L2_WEIGHT_AW-1:0]     l2_wgt_addr_o,

    // ====================================================================
    // 4. Status Feedback (To RegFile & Top FSM)
    // ====================================================================
    // Pulse indicating one IC's worth of weights has been fetched
    output logic                        ic_fetch_done_o,
    // Status indicating AGU is at an IC barrier, waiting for switch signal
    output logic                        agu_switch_ready_o,
    // Pulse indicating all weights for the current Tile task are fetched
    output logic                        agu_wgt_done_o
);

    // FSM State Definition
    typedef enum logic [1:0] {
        IDLE        = 2'd0, // Resting state
        FETCH_WIN   = 2'd1, // Active streaming of weights for current IC
        WAIT_SWITCH = 2'd2  // IC Boundary Barrier: Wait for Top FSM synchronization
    } agu_state_t;

    agu_state_t                 state_q, state_d;
    logic [HALFWORD_W-1:0]      win_cnt;        // Local counter for elements within current window
    logic [HALFWORD_W-1:0]      ic_cnt;         // Counter for total input channels processed
    logic [L2_WEIGHT_AW-1:0]    current_addr;   // Incremental L2 memory pointer

    // --------------------------------------------------------------------
    // Data Path - Sequential Logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q      <= IDLE;
            win_cnt      <= '0;
            ic_cnt       <= '0;
            current_addr <= '0;
        end else begin
            state_q <= state_d;

            if (start_pulse_i) begin
                // Atomic initialization of task counters
                current_addr <= wgt_base_addr_i;
                win_cnt      <= '0;
                ic_cnt       <= '0;
            end else begin
                // Increment address and local counter on successful L2 read
                if (l2_wgt_rd_en_o) begin
                    current_addr <= current_addr + 1'b1;
                    win_cnt      <= win_cnt + 1'b1;
                end

                // Reset window counter and increment channel counter upon barrier release
                if (state_q == WAIT_SWITCH && ctrl_switch_pulse_i) begin
                    win_cnt <= '0;
                    ic_cnt  <= ic_cnt + 1'b1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Control Path - Combinational Logic
    // --------------------------------------------------------------------
    always_comb begin
        // Default assignments to prevent latches
        state_d            = state_q;
        l2_wgt_rd_en_o     = 1'b0;
        agu_wgt_done_o     = 1'b0;
        ic_fetch_done_o    = 1'b0;
        agu_switch_ready_o = 1'b0;

        case (state_q)
            IDLE: begin
                // Start fetching if a valid length is provided
                if (start_pulse_i && (win_fetch_len_i != 0)) begin
                    state_d = FETCH_WIN;
                end
            end

            FETCH_WIN: begin
                // Issue read request if L1 Buffer has capacity
                if (!l1_wgt_almost_full_i) begin
                    l2_wgt_rd_en_o = 1'b1;
                end

                // Check for completion of the current spatial window (IC)
                if ((win_cnt == win_fetch_len_i - 1'b1) && !l1_wgt_almost_full_i) begin
                    ic_fetch_done_o = 1'b1;

                    // Check if this was the final input channel
                    if (!is_multi_ic_i || (ic_cnt == ic_num_i - 1'b1)) begin
                        agu_wgt_done_o = 1'b1; // Total task complete
                        state_d        = IDLE;
                    end else begin
                        // Enter barrier state to wait for Top FSM synchronization
                        state_d        = WAIT_SWITCH;
                    end
                end
            end

            WAIT_SWITCH: begin
                // Signal to Top FSM that AGU has reached the barrier and is ready to switch
                agu_switch_ready_o = 1'b1;

                // Resume fetching once the Top FSM pulses the release signal
                if (ctrl_switch_pulse_i) begin
                    state_d = FETCH_WIN;
                end
            end

            default: state_d = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Continuous Assignments
    // --------------------------------------------------------------------
    assign l2_wgt_addr_o = current_addr;

endmodule : csu_agu_weight
```

### agu_wb

#### csu_wb_agu_to_buf.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:17:16
 * @LastEditTime: 2026-04-02 10:01:49
 * @LastEditors: Qiao Zhang
 * @Description: Level-1 Write-Back Address Generation Unit (WB-AGU).
 *
 *               --- Architectural Context ---
 *               This module bridges the gap between the Compute Core (Deskew FIFO)
 *               and the L2 OFMap Buffer. It acts as a specialized slave-mode
 *               controller responsible for "normalizing" the output data.
 *
 *               --- Spatial Order Restoration ---
 *               The Systolic Array drains results in reverse-sequential order
 *               (e.g., Row 15 is drained first, Row 0 is drained last).
 *               This AGU restores the standard forward-order (Row 0 -> N)
 *               by utilizing descending address logic:
 *               1. Initial Address = Tile_Height - 1.
 *               2. Address decrements for every valid row received.
 *               3. Result: The first row drained (Row 15) is stored at the
 *                  bottom of the buffer, while the last row (Row 0) is stored at Base 0.
 *
 *               --- Zero-Overhead Execution ---
 *               Operates as a strobe-follower. It directly translates 'final_valid_i'
 *               pulses into buffer write transactions with zero pipeline latency.
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_wb_agu_to_buf.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_wb_agu_to_buf (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From CSU Shadow Registers)
    // ====================================================================
    // Synchronous trigger pulse to latch parameters and enter write-back mode
    input  logic                        start_pulse_i,
    // Actual number of valid rows in the current tile (Range: 1 to 16)
    input  logic [3:0]                  tile_h_i,

    // ====================================================================
    // 2. Compute Core Handshake (Slave Input)
    // ====================================================================
    // Data strobe from the Compute Core (Deskew FIFO) indicating a row is ready
    input  logic                        final_valid_i,

    // ====================================================================
    // 3. Buffer Interface (Destination Port)
    // ====================================================================
    // Synchronous write enable for the 16x16 OFMap Scratchpad
    output logic                        buf_wr_en_o,
    // 4-bit descending row address (index 0 to 15)
    output logic [3:0]                  buf_addr_o,

    // ====================================================================
    // 4. Status Feedback (To CSU Sync FSM)
    // ====================================================================
    // Status pulse indicating the local 16x16 buffer has been fully populated
    output logic                        agu_buf_done_o
);

    // Internal tracking registers
    logic [3:0] row_cnt;      // Tracks the number of rows successfully committed
    logic [3:0] current_addr; // The active decremental address pointer

    // --------------------------------------------------------------------
    // Addressing Logic & Counter Management (Sequential)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            row_cnt      <= '0;
            current_addr <= '0;
        end else if (start_pulse_i) begin
            // --- Atomic Parameter Latching ---
            // 【Bug Fix】: 硬件阵列永远排液 16 行，必须从 15 开始倒序，无视 tile_h_i
            current_addr <= 4'd15;
            row_cnt      <= '0;
        end else if (final_valid_i) begin
            current_addr <= current_addr - 4'd1;
            row_cnt      <= row_cnt + 4'd1;
        end
    end

    // --------------------------------------------------------------------
    // Output Combinational Logic
    // --------------------------------------------------------------------
    assign buf_wr_en_o    = final_valid_i;
    assign buf_addr_o     = current_addr;

    // Terminal Condition: Assert 'done' when the final valid row is captured
    // 【Bug Fix】: 必须严格等待满 16 个有效脉冲，否则会引发 Ping-Pong 提前翻转
    assign agu_buf_done_o = (final_valid_i && (row_cnt == 4'd15));

endmodule : csu_wb_agu_to_buf
```

#### csu_pooling_unit.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:26:12
 * @LastEditTime: 2026-04-02 19:17:56
 * @LastEditors: Qiao Zhang
 * @Description: 2x2 Spatial Pooling Unit (Max/Average Downsampling).
 *
 *               --- Architectural Overview ---
 *               This module performs 2x2 spatial downsampling on the output feature
 *               map (OFMap) drained from the systolic array. It bridges the
 *               'ofmap_buffer' and the 'External Write-Back AGU'.
 *
 *               --- Pooling Strategy (2-Step Reduction) ---
 *               1. Horizontal (1x2): Performed in parallel within a single cycle
 *                  across the 16-bank wide row vector (16 pixels -> 8 pooled values).
 *               2. Vertical (2x1): Performed sequentially across two temporal
 *                  tiles (Row Y and Row Y+1).
 *
 *               --- Storage & Throughput ---
 *               - Line Buffer: Internal registers store 16 Output Channels (OC)
 *                 of intermediate horizontal results (Even Rows) to be
 *                 accumulated with the subsequent Odd Row.
 *               - Processing Latency: 16 cycles per 16x16 tile (1 cycle per OC).
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_pooling_unit.sv
 */

/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01
 * @Description: Dynamic 2x2 Spatial Pooling Unit (Max/Average).
 *               - 支持动态 Tile 尺寸，复用 activate_row (OC数) 和 activate_col (输出宽度)。
 *               - 自动屏蔽无效列和通道，防止垃圾数据污染特征图。
 * @FilePath: /thesis/hardware/rtl/csu/csu_pooling_unit.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_pooling_unit (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Control & Parameter Interface (From Top FSM & RegFile)
    // ====================================================================
    input  logic                        pool_start_i,
    input  logic                        is_odd_row_i,
    input  logic                        pool_type_i,    // 0: MAX, 1: AVERAGE

    // 【新增】：动态边界参数
    input  logic [15:0]                 activate_row_i, // 实际需要处理的有效 OC 数 (Max: 16)
    input  logic [15:0]                 activate_col_i, // 池化后实际有效的水平像素数 (Max: 8)

    // ====================================================================
    // 2. OFMap Buffer Interface (Source)
    // ====================================================================
    output logic                        buf_rd_en_o,
    output logic [3:0]                  buf_rd_addr_o,
    input  logic signed[BYTE_W-1:0]    buf_rd_data_i [BANK_NUM_W],

    // ====================================================================
    // 3. Export Interface (Destination)
    // ====================================================================
    output logic                        pool_to_ext_req_o,
    output logic                        pool_out_valid_o,
    output logic signed [BYTE_W-1:0]    pool_out_data_o [8],
    output logic [3:0]                  pool_out_oc_idx_o,
    output logic                        pool_done_o
);

    logic signed[BYTE_W-1:0] line_buf [16][8];
    typedef enum logic [1:0] {IDLE, PROCESS, DONE} state_t;
    state_t state_q, state_d;
    logic [3:0] oc_cnt;

    // ====================================================================
    // A. 动态水平池化运算 (1x2 归约，带有边界屏蔽)
    // ====================================================================
    logic signed [BYTE_W-1:0] h_pooled [8];
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            // 【关键】：只有在有效宽度内的像素才进行真正的池化比较
            // 注意这里 i 是整数，与 activate_col_i 比较时会自动推断位宽，极其安全
            if (i < (32)'(activate_col_i)) begin
                if (pool_type_i == 1'b0) // MAX
                    h_pooled[i] = (buf_rd_data_i[2*i] > buf_rd_data_i[2*i+1]) ?
                                   buf_rd_data_i[2*i] : buf_rd_data_i[2*i+1];
                else                     // AVERAGE
                    h_pooled[i] = (buf_rd_data_i[2*i] + buf_rd_data_i[2*i+1]) >>> 1;
            end else begin
                h_pooled[i] = '0; // 越界部分强制置零
            end
        end
    end

    // ====================================================================
    // B. FSM 与动态通道截断 (控制 Vertical 边界)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q <= IDLE;
            oc_cnt  <= '0;
        end else begin
            state_q <= state_d;
            if (pool_start_i) begin
                oc_cnt <= '0;
            end else if (state_q == PROCESS) begin
                oc_cnt <= oc_cnt + 4'd1;
            end
        end
    end

    always_comb begin
        state_d           = state_q;
        buf_rd_en_o       = 1'b0;
        buf_rd_addr_o     = oc_cnt;
        pool_to_ext_req_o = 1'b0;
        pool_done_o       = 1'b0;

        case (state_q)
            IDLE: begin
                if (pool_start_i) state_d = PROCESS;
            end
            PROCESS: begin
                buf_rd_en_o = 1'b1;
                // 【关键】：动态截止条件。16通道时 16[3:0]-1 = 15; 6通道时 6[3:0]-1 = 5。完美匹配！
                if (oc_cnt == activate_row_i[3:0] - 4'd1) state_d = DONE;
            end
            DONE: begin
                pool_done_o = 1'b1;
                if (is_odd_row_i) pool_to_ext_req_o = 1'b1;
                state_d = IDLE;
            end
            default: state_d = IDLE;
        endcase
    end

    // ====================================================================
    // C. 动态垂直整合 (2x1 归约)
    // ====================================================================
    // 【修复新增】：增加读延迟对齐流水线寄存器
    logic process_q;
    logic[3:0] oc_cnt_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            process_q <= 1'b0;
            oc_cnt_q  <= '0;
        end else begin
            process_q <= (state_q == PROCESS);
            oc_cnt_q  <= oc_cnt;
        end
    end

    // ====================================================================
    // 修复前:
    // always_ff @(posedge clk_i) begin
    //     if (process_q) begin ...
    // ====================================================================

    // 修复后: 强制添加强同步复位，抹除上电 X 态
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            // 彻底清空 Line Buffer
            for (int i = 0; i < 16; i++) begin
                for (int j = 0; j < 8; j++) begin
                    line_buf[i][j] <= '0;
                end
            end
            // 彻底清空 Output Buffer
            for (int i = 0; i < 8; i++) begin
                pool_out_data_o[i] <= '0;
            end
        end else if (process_q) begin
            if (!is_odd_row_i) begin
                line_buf[oc_cnt_q] <= h_pooled;
            end else begin
                for (int i = 0; i < 8; i++) begin
                    if (i < (32)'(activate_col_i)) begin
                        if (pool_type_i == 1'b0) // MAX
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] > h_pooled[i]) ?
                                                   line_buf[oc_cnt_q][i] : h_pooled[i];
                        else                     // AVERAGE
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] + h_pooled[i]) >>> 1;
                    end else begin
                        pool_out_data_o[i] <= '0;
                    end
                end
            end
        end
    end

    logic pool_valid_q;
    logic [3:0] pool_oc_idx_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            pool_valid_q  <= 1'b0;
            pool_oc_idx_q <= '0;
        end else begin
            // 【修复更改】：与流水线的执行状态 process_q 严格绑定
            pool_valid_q  <= process_q && is_odd_row_i;
            pool_oc_idx_q <= oc_cnt_q;
        end
    end

    assign pool_out_valid_o  = pool_valid_q;
    assign pool_out_oc_idx_o = pool_oc_idx_q;

endmodule : csu_pooling_unit
```

#### csu_wb_agu_to_ext.sv
```systemverilog

/**
 * @Author: Qiao Zhang
 * @Description: Level-3 Write-Back Address Generation Unit (WB-AGU to DMA).
 *               - Completely rewritten to support Multi-Burst logic for Pooling.
 *               - Eliminated redundant col_cnt. Export is exactly 1 ROW per cycle.
 *               - Solved the 1-cycle pipeline delay to prevent duplicated Row 0.
 */
`timescale 1ns/1ps
`include "def_basic.sv"

module csu_wb_agu_to_ext (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,
    input  logic                        task_start_i, //[新增] 全局任务启动脉冲，用于清零全局地址
    input  logic                        burst_req_i,  //[新增] 触发一次导出
    input  logic [4:0]                  burst_len_i,  // [新增] 每次导出几行 (池化为1, 直通为activate_row)
    input  logic [WORD_W-1:0]           wb_ext_saddr_i,
    input  logic [WORD_W-1:0]           wb_ext_lstride_i,
    input  logic                        dma_ready_i,
    output logic                        dma_valid_o,
    output logic [WORD_W-1:0]           dma_addr_o,

    output logic                        buf_rd_en_o,
    output logic [3:0]                  buf_rd_addr_o,
    output logic                        agu_ext_done_o
);

    typedef enum logic[1:0] {IDLE, FETCH} state_t;
    state_t state_q, state_d;

    logic [15:0] global_row_cnt; // [核心] 跨越多次 Burst 持续累加的全局行计数器
    logic [4:0]  rd_addr_q;      // 单次 Burst 内的 SRAM 读取指针
    logic [4:0]  out_cnt_q;      // 单次 Burst 内已成功送入 DMA 的计数
    logic        valid_q;        // 标记 SRAM 吐出的数据是否已就绪

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q        <= IDLE;
            global_row_cnt <= '0;
            rd_addr_q      <= '0;
            out_cnt_q      <= '0;
            valid_q        <= 1'b0;
        end else begin
            state_q <= state_d;

            if (task_start_i) begin
                // 只有全局 Task Start 才能清零全局地址
                global_row_cnt <= '0;
                rd_addr_q      <= '0;
                out_cnt_q      <= '0;
                valid_q        <= 1'b0;
            end else if (state_q == IDLE && burst_req_i) begin
                // 每次发起新的 Burst 请求，重置局部指针
                rd_addr_q <= '0;
                out_cnt_q <= '0;
                valid_q   <= 1'b0;
            end else if (state_q == FETCH) begin
                // 1. 数据成功被 DMA 取走
                if (dma_valid_o && dma_ready_i) begin
                    out_cnt_q      <= out_cnt_q + 5'd1;
                    global_row_cnt <= global_row_cnt + 16'd1; // 全局地址推进一步
                end

                // 2. 发出了 SRAM 读请求
                if (buf_rd_en_o) begin
                    rd_addr_q <= rd_addr_q + 5'd1;
                end

                // 3. 维护有效标志 (1拍流水线延迟)
                if (buf_rd_en_o) begin
                    valid_q <= 1'b1;
                end else if (dma_valid_o && dma_ready_i) begin
                    valid_q <= 1'b0;
                end
            end
        end
    end

    always_comb begin
        state_d        = state_q;
        buf_rd_en_o    = 1'b0;
        dma_valid_o    = valid_q;
        agu_ext_done_o = 1'b0;

        case (state_q)
            IDLE: begin
                // 注意：排除 task_start_i 本身的高电平，防止同时触发
                if (burst_req_i && !task_start_i) state_d = FETCH;
            end

            FETCH: begin
                // 发起预取：还没达到本次 Burst 长度，并且(总线数据被取空 或 本拍即将被取走)
                if (rd_addr_q < burst_len_i) begin
                    if (!valid_q || dma_ready_i) begin
                        buf_rd_en_o = 1'b1;
                    end
                end

                // 结束判定：本次 Burst 要求的数据量已全部成功送出
                if (out_cnt_q == burst_len_i) begin
                    agu_ext_done_o = 1'b1;
                    state_d        = IDLE;
                    dma_valid_o    = 1'b0;
                end
            end
            default: state_d = IDLE;
        endcase
    end

    // DMA 外部地址：用持续累加的全局行号 * Line Stride
    assign dma_addr_o    = wb_ext_saddr_i + (global_row_cnt * wb_ext_lstride_i);
    // SRAM 读取地址：只取局部指针的低 4 位
    assign buf_rd_addr_o = rd_addr_q[3:0];

endmodule

```

### ctrl
#### csu_l1_sync_ctrl.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: CSU for synchronizing L1 Memory and Compute Unit
 *               - Fixed SystemVerilog static inline initialization trap causing deadlocks.
 *               - Hardened arithmetic bit-widths to prevent silent truncation.
 * @FilePath: /thesis/hardware/rtl/csu/ctrl/csu_l1_sync_ctrl.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_l1_sync_ctrl (
    input   logic                       clk_i,
    input   logic                       rst_async_n_i,
    input   logic                       start_pulse_i,
    input   logic                       fc_mode_i,
    input   logic [WORD_W-1:0]          fc_cycles_num_i,
    input   logic [KERNEL_WIDTH-1:0]    kernel_w_i,
    input   logic [KERNEL_WIDTH-1:0]    kernel_h_i,
    input   logic                       is_multi_input_channels_i,
    input   logic [BYTE_W-1:0]          conv_multi_win_num_i,
    input   logic                       is_last_layer_compute_i,
    input   logic                       agu_switch_ready_i,
    output  logic                       ctrl_switch_pulse_o,
    output  logic                       reg_switch_en_o,

    input   logic                       l1_bias_empty_i,
    input   logic                       l1_bias_full_i,
    output  logic                       l1_bias_pop_o,

    input   logic                       l1_weight_empty_i,
    output  logic                       l1_weight_pop_o,
    output  logic                       l1_weight_reload_o,

    input   logic                       l1_ifmap_empty_i,
    output  logic                       l1_ifmap_pop_o,
    output  logic                       l1_ifmap_reload_o,
    input   logic                       conv_row_has_fed_i,
    input   logic                       conv_win_has_fed_i,

    output  logic                       compute_preload_o,
    output  logic                       compute_drain_o,
    output  logic                       compute_win_done_o,
    output  logic                       compute_wb_start_o,
    input   logic                       compute_wb_done_i,
    output  logic                       compute_done_o,
    output  logic                       busy_o
);
    localparam logic [7:0] COMPUTE_DRAIN_NUM = 8'(BANK_NUM_H);
    localparam logic [7:0] PRELOAD_WAIT_NUM  = 8'(BANK_NUM_H);

    var logic                       conv_win_has_fed_latch;
    logic [7:0]                     more_cycles2win_num;
    logic [7:0]                     more_cycles2win_cnt;

    logic [7:0]                     preload_wait_cnt;
    logic                           preload_wait_done;

    logic [7:0]                     conv_multi_win_cnt;
    logic                           conv_multi_win_done;
    logic [WORD_W-1:0]              fc_cycles_cnt;
    logic                           fc_cycles_done;
    logic                           compute_drain_done;
    logic [7:0]                     compute_drain_cnt;

    logic                           next_ifmap_pop;

    typedef enum logic [2:0] {
        IDLE            = 3'd0,
        RELOAD          = 3'd1,
        WAIT_DATA       = 3'd2,
        PRELOAD_PULSE   = 3'd3,
        COMPUTE         = 3'd4,
        SWITCH          = 3'd5,
        DRAIN           = 3'd6,
        WB              = 3'd7
    } csu_l1ctrl_t;

    always_comb begin
        more_cycles2win_num = 8'(BANK_NUM_W) - 8'd1;
    end

    csu_l1ctrl_t state_curr, state_next;
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if(!rst_async_n_i) state_curr <= IDLE;
        else               state_curr <= state_next;
    end

    always_comb begin : next_state_logic
        state_next = state_curr;
        case (state_curr)
            IDLE            : if(start_pulse_i) state_next = RELOAD;
            RELOAD          : state_next = WAIT_DATA;
            WAIT_DATA       : if((!l1_bias_empty_i) && (!l1_weight_empty_i) && (!l1_ifmap_empty_i))
                                  state_next = PRELOAD_PULSE;
            PRELOAD_PULSE   : if(preload_wait_done) state_next = COMPUTE;
            COMPUTE         : begin
                                  if(fc_mode_i) begin
                                      if(fc_cycles_done) state_next = DRAIN;
                                  end else begin
                                      if(compute_win_done_o) begin
                                        if(is_multi_input_channels_i && (conv_multi_win_cnt < conv_multi_win_num_i - 1'b1))
                                            state_next = SWITCH;
                                        else
                                            state_next = DRAIN;
                                      end
                                  end
                              end
            SWITCH          : begin
                                    if(agu_switch_ready_i)    begin// Note: Must has at least conv_multi_win_num_i times l1_switch_done_i
                                        if(conv_multi_win_done)
                                            state_next  =  DRAIN;
                                        else
                                            state_next  =  COMPUTE;
                                    end
                              end
            DRAIN           : if(compute_drain_done) state_next = WB;
            WB              : if(compute_wb_done_i) begin
                                    if(is_last_layer_compute_i) state_next = IDLE;
                                    else
                                        if(!fc_mode_i)  state_next = WAIT_DATA; // you could back directly to IDLE/RELOAD, due to we need to use the win_start_ptr to backtrack in single input channel conv mode
                                        else            state_next = RELOAD;
                              end
            default         : state_next = IDLE;
        endcase
    end

    always_comb begin : comb_output_logic
        preload_wait_done   = 1'b0;
        compute_preload_o   = 1'b0;
        l1_bias_pop_o       = 1'b0;
        l1_weight_pop_o     = 1'b0;
        l1_ifmap_pop_o      = 1'b0;
        l1_weight_reload_o  = 1'b0;
        l1_ifmap_reload_o   = 1'b0;
        compute_done_o      = 1'b0;
        conv_multi_win_done = 1'b0;
        compute_wb_start_o  = 1'b0;
        compute_win_done_o  = 1'b0;
        compute_drain_o     = 1'b0;
        fc_cycles_done      = 1'b0;
        compute_drain_done  = 1'b0;
        ctrl_switch_pulse_o = 1'b0;
        reg_switch_en_o     = 1'b0;

        case (state_curr)
            IDLE        :   reg_switch_en_o = 1'b1;
            RELOAD      :   begin
                                l1_weight_reload_o = 1'b1;
                                l1_ifmap_reload_o  = 1'b1;
                            end
            WAIT_DATA   :   reg_switch_en_o = 1'b1;
            PRELOAD_PULSE: begin
                compute_preload_o = (preload_wait_cnt == 8'd0) ? 1'b1 : 1'b0;
                l1_bias_pop_o     = (preload_wait_cnt == 8'd0) ? 1'b1 : 1'b0;
                if(preload_wait_cnt == PRELOAD_WAIT_NUM) preload_wait_done = 1'b1;
            end
            COMPUTE: begin
                if(fc_mode_i) begin
                    if (!l1_weight_empty_i && !l1_ifmap_empty_i) begin
                        l1_weight_pop_o = 1'b1;
                        l1_ifmap_pop_o  = 1'b1;
                    end
                    if(fc_cycles_cnt == (fc_cycles_num_i - 1'b1)) fc_cycles_done = 1'b1;
                end else begin
                    // Phase 2: Skew Engine draining (No more popping)
                    if (conv_win_has_fed_latch) begin
                        if(more_cycles2win_cnt == (more_cycles2win_num - 8'd1))
                            compute_win_done_o = 1'b1;
                    end else begin
                        // Phase 1: Active Popping
                        // [Bug Fix] Inlined the ifmap_ready logic directly into the condition to prevent
                        // the simulator from treating it as a time-zero static initialization block.
                        if (!l1_weight_empty_i && (next_ifmap_pop ? (!l1_ifmap_empty_i) : 1'b1)) begin
                            l1_weight_pop_o = 1'b1;
                            l1_ifmap_pop_o  = next_ifmap_pop;
                        end
                    end
                end
            end
            SWITCH: begin
                ctrl_switch_pulse_o = 1'b1;
                l1_weight_reload_o  = 1'b1;
                l1_ifmap_reload_o   = 1'b1;
                if(!fc_mode_i && conv_multi_win_cnt == (8'(conv_multi_win_num_i) - 8'd1))
                    conv_multi_win_done = 1'b1;
            end
            DRAIN: begin
                compute_drain_o = 1'b1;
                if(compute_drain_cnt == (COMPUTE_DRAIN_NUM - 8'd1)) begin
                    compute_drain_done = 1'b1;
                    compute_wb_start_o = 1'b1; // 在 DRAIN 的最后一拍产生单拍脉冲
                end
            end
            WB: ;
            default: ;
        endcase
    end

    // ====================================================================
    // FSM 时序逻辑与计数器管理 (具备多行循环自动清零能力)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            preload_wait_cnt       <= '0;
            busy_o                 <= 1'b0;
            more_cycles2win_cnt    <= '0;
            conv_win_has_fed_latch <= 1'b0;
            conv_multi_win_cnt     <= '0;
            fc_cycles_cnt          <= '0;
            compute_drain_cnt      <= '0;
            next_ifmap_pop         <= 1'b1;
        end else begin
            // ----------------------------------------------------
            // 【核心修复】状态隔离：只要不在对应状态，立刻清零残留状态
            // ----------------------------------------------------
            if (state_curr != COMPUTE) begin
                fc_cycles_cnt           <= '0;
                more_cycles2win_cnt     <= '0;
                conv_win_has_fed_latch  <= 1'b0;
                next_ifmap_pop          <= 1'b1; //[修复] 确保下一次计算首拍必定 Pop
            end

            if (state_curr != PRELOAD_PULSE) begin
                preload_wait_cnt       <= '0;   // [修复] 确保下一次 Preload 重新计数
            end

            if (state_curr != DRAIN) begin
                compute_drain_cnt      <= '0;   // [修复] 确保下一次 Drain 重新排液
            end

            if (state_curr == DRAIN || state_curr == IDLE) begin
                conv_multi_win_cnt <= '0;
            end

            // ----------------------------------------------------
            // 正常状态累加逻辑
            // ----------------------------------------------------
            case (state_curr)
                IDLE: begin
                    busy_o <= 1'b0;
                end
                RELOAD: begin
                    busy_o <= 1'b1;
                end
                WAIT_DATA: begin
                    busy_o <= 1'b1;
                end
                PRELOAD_PULSE: begin
                    preload_wait_cnt <= preload_wait_cnt + 8'd1;
                end
                COMPUTE: begin
                    if (!fc_mode_i) begin
                        if (conv_win_has_fed_i || conv_win_has_fed_latch) begin
                            conv_win_has_fed_latch <= 1'b1;
                            more_cycles2win_cnt    <= more_cycles2win_cnt + 8'd1;
                        end else begin
                            if (conv_row_has_fed_i)   next_ifmap_pop <= 1'b1;
                            else if (l1_ifmap_pop_o)  next_ifmap_pop <= 1'b0;
                        end
                    end else begin
                        if (!l1_weight_empty_i && !l1_ifmap_empty_i)
                            fc_cycles_cnt <= fc_cycles_cnt + 1'b1;
                    end
                end
                SWITCH: begin
                        if(agu_switch_ready_i)
                            conv_multi_win_cnt <= conv_multi_win_cnt + 1'b1 ;
                        end
                DRAIN: begin
                    compute_drain_cnt  <= compute_drain_cnt + 8'd1;
                end
                default: ;
            endcase
        end
    end
endmodule
```

#### csu_regfile.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:34:01
 * @LastEditTime: 2026-04-02 19:32:08
 * @LastEditors: Qiao Zhang
 * @Description: CSU Central Register File with Shadow-Bank Architecture.
 *
 *               --- Architectural Design: Shadow Buffering ---
 *               This module implements a "Dual-Bank" configuration system to support
 *               Decoupled Access-Execute (DAE).
 *               1. Pending Bank: CPU-accessible bank used to stage the NEXT task's
 *                  parameters while the hardware is busy.
 *               2. Active Bank: Hardware-locked bank that provides stable control
 *                  signals to the AGUs and Compute Core during execution.
 *               3. Atomic Latch: Upon task completion, the hardware pulses
 *                  'update_active_o' to promote the Pending Bank to the Active Bank.
 *
 *               --- Debugging & Monitoring ---
 *               Real-time hardware progress (Tile and IC counters) is aliased into
 *               the upper 16 bits of the configuration registers, allowing software
 *               to poll progress via a single 32-bit bus read.
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_regfile.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_csu.sv"

module csu_regfile (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. CPU Bus Interface (System Access Port)
    // ====================================================================
    input  logic                        cpu_we_i,
    // [Fix]: Increased to 7 bits to support addresses up to 0x54 (84 decimal)
    input  logic [6:0]                  cpu_addr_i,
    input  logic [31:0]                 cpu_wdata_i,
    output logic [31:0]                 cpu_rdata_o,

    // ====================================================================
    // 2. Hardware Feedback Interface (CSU Internal)
    // ====================================================================
    // Barrier signal: High when hardware is at a safe state to swap parameters
    input  logic                        task_switch_en_i,
    input  logic                        hw_busy_i,
    // Real-time telemetry from FSM/AGUs
    input  logic [15:0]                 hw_compute_cnt_i,
    input  logic [15:0]                 hw_tile_cnt_i,
    input  logic [15:0]                 hw_ic_cnt_i,
    // Interrupt strobes
    input  logic                        hw_tile_done_i,
    input  logic                        hw_layer_done_i,

    // ====================================================================
    // 3. Control & Parameter Dispatch
    // ====================================================================
    // Status pulse: Indicates the Active Bank has been refreshed
    output logic                        update_active_o,
    // Shadowed configuration struct for the entire accelerator
    output csu_cfg_t                    active_cfg_o
);

    // --- Internal Storage ---
    csu_cfg_t pending_regs;        // Staging area for the next task
    logic     update_pending_flag; // Software trigger to request a bank swap
    logic     tile_done_irq;       // Latch for Tile completion interrupt
    logic     layer_done_irq;      // Latch for Layer completion interrupt

    // --------------------------------------------------------------------
    // Write Path: Sequential Logic (CPU -> Pending Bank / IRQ Clear)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            pending_regs        <= '0;
            update_pending_flag <= 1'b0;
            tile_done_irq       <= 1'b0;
            layer_done_irq      <= 1'b0;
        end else begin
            // Clear the trigger flag once the hardware acknowledges the update
            if (update_active_o) update_pending_flag <= 1'b0;

            // Set Interrupt latches upon hardware completion pulses
            if (hw_tile_done_i)  tile_done_irq  <= 1'b1;
            if (hw_layer_done_i) layer_done_irq <= 1'b1;

            if (cpu_we_i) begin
                case (cpu_addr_i)
                    7'h00: begin // [GLOBAL_CTRL]
                        pending_regs.gctrl  <= cpu_wdata_i[7:0];
                        update_pending_flag <= cpu_wdata_i[8];
                    end
                    7'h04: begin // [GLOBAL_STATUS / IRQ_CLEAR]
                        // Write-1-to-Clear (W1C) logic
                        if (cpu_wdata_i[1]) tile_done_irq  <= 1'b0;
                        if (cpu_wdata_i[2]) layer_done_irq <= 1'b0;
                    end
                    7'h08: {pending_regs.compute_num, pending_regs.tile_num} <= cpu_wdata_i;
                    7'h0C: pending_regs.ic_num   <= cpu_wdata_i[15:0];
                    7'h10: {pending_regs.col_mask[15:0], pending_regs.row_mask} <= cpu_wdata_i;
                    7'h14: begin // [BANK_CONFIG & MASK_EXT]
                        pending_regs.ifmap_sel       <= cpu_wdata_i[1:0];
                        pending_regs.ofmap_sel       <= cpu_wdata_i[3:2];
                        pending_regs.dma_sel         <= cpu_wdata_i[5:4];
                        pending_regs.bias_sel        <= cpu_wdata_i[6];
                        pending_regs.col_mask[22:16] <= cpu_wdata_i[30:24];
                    end
                    7'h20: pending_regs.ifmap_base      <= cpu_wdata_i;
                    7'h24: pending_regs.wgt_base        <= cpu_wdata_i;
                    7'h28: pending_regs.bias_base       <= cpu_wdata_i;
                    7'h30: {pending_regs.tile_h, pending_regs.tile_w, pending_regs.k_h, pending_regs.k_w} <= cpu_wdata_i;
                    7'h34: pending_regs.fc_len          <= cpu_wdata_i;
                    7'h3C: pending_regs.win_fetch_len   <= cpu_wdata_i;
                    // --- Level-2 Write-Back (DRAM) Parameters ---
                    7'h48: pending_regs.wb_ext_saddr    <= cpu_wdata_i;
                    7'h4C: pending_regs.wb_ext_istride  <= cpu_wdata_i;
                    7'h50: {pending_regs.activate_col, pending_regs.activate_row} <= cpu_wdata_i;
                    7'h54: pending_regs.wb_ext_lstride  <= cpu_wdata_i;
                    default: ;
                endcase
            end
        end
    end

    // --------------------------------------------------------------------
    // Read Path: Combinational Logic (Register Polling)
    // --------------------------------------------------------------------
    always_comb begin
        cpu_rdata_o = '0;
        case (cpu_addr_i)
            7'h00: cpu_rdata_o = {23'd0, update_pending_flag, pending_regs.gctrl};
            7'h04: cpu_rdata_o = {29'd0, layer_done_irq, tile_done_irq, hw_busy_i};
            // Counter Aliasing: [Upper 16: Hardware Progress | Lower 16: Task Total]
            7'h08: cpu_rdata_o = {hw_compute_cnt_i, pending_regs.tile_num};
            7'h0C: cpu_rdata_o = {hw_ic_cnt_i,   pending_regs.ic_num};
            7'h10: cpu_rdata_o = {pending_regs.col_mask[15:0], pending_regs.row_mask};
            7'h14: cpu_rdata_o = {1'b0, pending_regs.col_mask[22:16], 17'd0, pending_regs.bias_sel, pending_regs.dma_sel, pending_regs.ofmap_sel, pending_regs.ifmap_sel};
            7'h20: cpu_rdata_o = pending_regs.ifmap_base;
            7'h24: cpu_rdata_o = pending_regs.wgt_base;
            7'h28: cpu_rdata_o = pending_regs.bias_base;
            7'h30: cpu_rdata_o = {pending_regs.tile_h, pending_regs.tile_w, pending_regs.k_h, pending_regs.k_w};
            7'h34: cpu_rdata_o = pending_regs.fc_len;
            7'h3C: cpu_rdata_o = pending_regs.win_fetch_len;
            7'h48: cpu_rdata_o = pending_regs.wb_ext_saddr;
            7'h4C: cpu_rdata_o = pending_regs.wb_ext_istride;
            7'h50: cpu_rdata_o = {pending_regs.activate_col, pending_regs.activate_row};
            7'h54: cpu_rdata_o = pending_regs.wb_ext_lstride;
            // Standard Error Signature for illegal access
            default: cpu_rdata_o = 32'hDEADBEEF;
        endcase
    end

    // --------------------------------------------------------------------
    // Shadow Update Control: Atomic Latch Mechanism
    // --------------------------------------------------------------------
    // An update occurs if:
    // 1. Software has requested an update (update_pending_flag).
    // 2. Hardware isIDLE (!hw_busy_i)
    assign update_active_o = update_pending_flag && !hw_busy_i;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            active_cfg_o <= '0;
        end else if (update_active_o) begin
            // Synchronous update of the execution plane
            active_cfg_o <= pending_regs;
        end
    end

endmodule : csu_regfile
```

## Include

### def_basic.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:49:24
 * @LastEditTime: 2026-03-31 16:30:17
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/include/def_basic.sv
 */

`ifndef DEF_BASIC
    `define DEF_BASIC

    package def_basic;
        // parameter int KERNEL_WIDTH = 3; // bits width of kernel, biggest is 3 bits
        // parameter int MAX_KERNEL_W = 2**KERNEL_WIDTH; // The biggest width of kernel
        // parameter int MAX_KERNEL_H = MAX_KERNEL_W;
        parameter int WORD_W            = 32;
        parameter int BYTE_W            = 8;
        parameter int HALFWORD_W        = 16;
    endpackage

    import def_basic::*;
`endif
```

### def_memory.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-15 20:00:35
 * @LastEditTime: 2026-04-01 11:25:55
 * @LastEditors: Qiao Zhang
 * @Description: Memory Unit definitions(Data types, Constant, ...) in the memory project
 * @FilePath: /thesis/hardware/rtl/include/def_memory.sv
 */

`ifndef     DEF_MEMORY
    `define     DEF_MEMORY

    package def_memory;

        parameter int KERNEL_WIDTH = 3; // bits width of kernel, biggest is 3 bits
        parameter int MAX_KERNEL_W = 2**KERNEL_WIDTH; // The biggest width of kernel
        parameter int MAX_KERNEL_H = MAX_KERNEL_W;

        // ==========================================
        // 1. Data Width Definitions
        // ==========================================
        parameter int INT_W = 8;
        parameter int ACC_W = 32;

        // ==========================================
        // 2. Physical Dimensions (Banks)
        // ==========================================
        // Must match the MAC array size (16x16)
        parameter int BANK_NUM_W   = 16; // 16 Banks for Width/IFMap/OFMap
        parameter int BANK_NUM_H   = 16; // 16 Banks for Height/Weight/Bias
        parameter int BANK_WIDTH_W = $clog2(BANK_NUM_W); // 4 bits
        parameter int BANK_WIDTH_H = $clog2(BANK_NUM_H); // 4 bits

        // ==========================================
        // 3. L2 SRAM BANK
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L2_IFMAP_BANK     = BANK_NUM_W + MAX_KERNEL_W -1; // 23 banks for width of l1 ifmap buffer
        parameter int L2_OFMAP_BANK     = 16;
        parameter int L2_WEIGHT_BANK    = 16;
        parameter int L2_BIAS_BANK      = 16;
        parameter int L2_IFMAP_BANK_AW  = $clog2(L2_IFMAP_BANK);
        parameter int L2_OFMAP_BANK_AW  = $clog2(L2_OFMAP_BANK);
        parameter int L2_WEIGHT_BANK_AW = $clog2(L2_WEIGHT_BANK);
        parameter int L2_BIAS_BANK_AW   = $clog2(L2_BIAS_BANK);

        // ==========================================
        // 4. L2 SRAM Depths (Per Bank)
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L2_IFMAP_DEPTH  = 1024;
        parameter int L2_OFMAP_DEPTH  = 16;
        parameter int L2_WEIGHT_DEPTH = 1024;
        parameter int L2_BIAS_DEPTH   = 16;

        // ==========================================
        // 5. L2 SRAM Address Widths
        // ==========================================
        parameter int L2_IFMAP_AW  = $clog2(L2_IFMAP_DEPTH);
        parameter int L2_OFMAP_AW  = $clog2(L2_OFMAP_DEPTH);
        parameter int L2_WEIGHT_AW = $clog2(L2_WEIGHT_DEPTH);
        parameter int L2_BIAS_AW   = $clog2(L2_BIAS_DEPTH);

        // ==========================================
        // 6. L1 SRAM Depths
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L1_IFMAP_DEPTH  = MAX_KERNEL_H; // 8
        parameter int L1_IFMAP_WIDTH  = BANK_NUM_W + MAX_KERNEL_W -1; // 23 banks for width of l1 ifmap buffer
        parameter int L1_BIAS_DEPTH   = BANK_NUM_H; // 16
        parameter int L1_BIAS_WIDTH   = BANK_NUM_W; // 16
        parameter int L1_WEIGHT_WIDTH = BANK_NUM_H;
        parameter int L1_WEIGHT_DEPTH = 64;

        // ==========================================
        // 7. L1 SRAM Address Widths
        // ==========================================
        parameter int L1_IFMAP_AW  = $clog2(L1_IFMAP_DEPTH);
        parameter int L1_WEIGHT_AW = $clog2(L1_WEIGHT_DEPTH);
        parameter int L1_BIAS_AW   = $clog2(L1_BIAS_DEPTH);
        // parameter int L1_OFMAP_AW  = $clog2(L2_OFMAP_DEPTH);
    endpackage

    import def_memory::*;
`endif
```

### def_csu.sv
```systemverilog
/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:29:02
 * @LastEditTime: 2026-04-02 17:18:54
 * @LastEditors: Qiao Zhang
 * @Description: Control & Status Unit definitions(Data types, Constant, ...) in the csu project
 * @FilePath: /thesis/hardware/rtl/include/def_csu.sv
 */

`ifndef DEF_CSU
    `define DEF_CSU
    package def_csu;
        typedef struct packed {
            // [0x00] Global Control
            logic [7:0]  gctrl;         // [0]:START, [1]:MODE, [2]:SKEW, [3]:IC_LOOP,
                                        // [4]:POOL_EN, [6:5]:POOL_TYPE, [7]:WB_EXT_EN

            // [0x08, 0x0C] Task Limits
            logic[15:0] compute_num;    // Total compute times which is needed of this tile
            logic [15:0] tile_num;      // Total number of tiles
            logic [15:0] ic_num;        // Total number of input channels (IC)

            // [0x10, 0x14] Masks & Banks
            logic [15:0] row_mask;      // 16-bit weight row mask
            logic [22:0] col_mask;      // 23-bit IFMap/bias column mask (16+7)
            logic [1:0]  ifmap_sel;     // IFMap cluster select (A/B)
            logic [1:0]  ofmap_sel;     // OFMap cluster select (A/B - ping-pong)
            logic [1:0]  dma_sel;       // IFMap DMA load select
            logic        bias_sel;
            // [0x20 - 0x28] L2 Base Addresses
            logic [31:0] ifmap_base;    // Input feature map base address
            logic [31:0] wgt_base;      // Weight base address
            logic [31:0] bias_base;     // Bias base address

            // [0x30 - 0x3C] Geometry & Fetch
            logic [7:0]  k_w, k_h;      // Kernel width and height
            logic [7:0]  tile_w, tile_h;// Tile width and height
            logic [31:0] fc_len;        // Fully-connected layer cycle count
            logic [31:0] win_fetch_len; // Single-channel weight fetch length

            // [0x48 - 0x54] WB-EXT 4-Parameters (DRAM Write-back)
            logic [31:0] wb_ext_saddr;   // External start base address
            logic [31:0] wb_ext_istride; // Inter-image stride
            logic [31:0] wb_ext_lstride; // Line stride
            logic [15:0] activate_row;   // Effective write-back row count
            logic [15:0] activate_col;   // Effective write-back column count
        } csu_cfg_t;

    endpackage

    import def_csu::*;

`endif
```

# Model and Scripts

## LeNet5
```python
'''
 @Author: Qiao Zhang
 @Date: 2025-12-17 14:29:49
 @LastEditTime: 2026-03-29 12:00:22
 @LastEditors: Qiao Zhang
 @Description: Model a LeNet5 model
 @FilePath: /thesis/model/src/LeNet/LeNet5.py
'''
import torch
import torch.nn as nn

# Define a module: LeNet
class LeNet5(nn.Module):
    '''
    A classical LeNet Neural Network: for MNIST dataset:
    Structure: Conv2d -> ReLU -> Pool -> Conv2d -> ReLU -> Pool -> FC -> FC
    '''
    def __init__(self):
        super().__init__()# Init father module attribute

        #===============================
        # Start to establish Module layers
        #===============================

        # feature extraction
        self.features = nn.Sequential(
            # [Batch, 1, 28, 28] -> [Batch, 6, 28, 28]
            nn.Conv2d(1, 6, kernel_size=5, padding=2),
            nn.ReLU(),
            # [Batch, 6, 28, 28] -> [Batch, 6, 14, 14]
            nn.MaxPool2d(kernel_size=2,stride=2),
            # [Batch, 6, 14, 14] -> [Batch, 16, 10, 10]
            nn.Conv2d(6, 16, kernel_size=5),
            nn.ReLU(),
            # [Batch, 16, 10, 10] -> [Batch, 16, 5, 5]
            nn.MaxPool2d(kernel_size=2, stride=2)
        )

        # Classifier head
        self.classifier = nn.Sequential(
            # [Batch, 16, 5, 5] -> [Batch, 16*5*5]
            nn.Flatten(),
            # [Batch, 400] -> [Batch, 120]
            nn.Linear(16*5*5, 120),
            nn.ReLU(inplace=True),
            # [Batch, 120] -> [Batch, 84]
            nn.Linear(120, 84),
            nn.ReLU(inplace=True),
            # [Batch, 84] -> [Batch, 10]
            nn.Linear(84, 10)
        )

    def forward(self, x):
        x = self.features(x)
        x = self.classifier(x)
        return x
```

## Scripts

### export_conv1.py
```python
'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Architecture)
 @Date: 2026-04-02
 @Description: 对齐硬件签名的 Conv1 导出脚本。
               1. 将 IFMap 视为 Signed Int8 参与运算。
               2. 严格执行硬件 PPU (Post-Processing Unit) 顺序。
               3. 输出 Hex 适配 16x16 阵列的 6-OC 映射。
'''

import torch
import torch.nn as nn
import os
import numpy as np
import sys

# ==================== 1. 全局配置 ====================
SCALE_FACTOR = 128.0   # Q1.7 缩放因子
QUANT_SHIFT  = 8       # 硬件右移位数 (shift_num_i)

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

# 硬件初始化文件存放路径
CONV1_DIR = "../../../hardware/rtl/init_files/conv1"
CONV2_DIR = "../../../hardware/rtl/init_files/conv2"

for d in [CONV1_DIR, CONV2_DIR]:
    if not os.path.exists(d):
        os.makedirs(d)

# ==================== 2. 硬件模拟工具函数 ====================
def to_fixed(value, scale):
    ''' 将浮点权重转换为 Q1.7 有符号定点数 '''
    scaled_val = value * scale
    int_val = int(round(scaled_val))
    return max(min(int_val, 127), -128)

def to_hex(val, width=8):
    ''' 生成适配 Verilog $readmemh 的补码 Hex '''
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    ''' 模拟硬件 8-bit 有符号饱和截断 '''
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

# ==================== 3. 主流程 ====================
def main():
    print("--- 1. Loading Model ---")
    device = torch.device("cpu")
    from LeNet5 import LeNet5
    net = LeNet5()

    weight_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    if os.path.exists(weight_path):
        net.load_state_dict(torch.load(weight_path, map_location=device, weights_only=True))
        print(f"Loaded weights from {weight_path}")
    else:
        print("WARNING: Using random weights (pth not found).")

    net.eval()
    w_tensor = net.features[0].weight.data # (6, 1, 5, 5)
    b_tensor = net.features[0].bias.data   # (6)

    # ---------------------------------------------------------
    # 2. 导出 Conv1 权重 (48-bit Packed for 6 OC)
    # ---------------------------------------------------------
    print("--- 2. Exporting Weights & Bias ---")
    K, C, R, S = w_tensor.shape # 6, 1, 5, 5
    weight_hex_lines = []
    np_weights = np.zeros((K, R, S), dtype=np.int32)

    for r in range(R):
        for s in range(S):
            line_hex = ""
            # 按照硬件通道顺序拼接: CH5 CH4 CH3 CH2 CH1 CH0
            for k in range(K-1, -1, -1):
                val_f = w_tensor[k, 0, r, s].item()
                val_i = to_fixed(val_f, SCALE_FACTOR)
                np_weights[k, r, s] = val_i
                line_hex += to_hex(val_i, 8)
            weight_hex_lines.append(line_hex)

    with open(os.path.join(CONV1_DIR, "conv1_weights.hex"), "w") as f:
        f.write("\n".join(weight_hex_lines))

    # 导出偏置 (32-bit)
    bias_hex_lines = []
    np_bias = np.zeros(K, dtype=np.int32)
    for k in range(K):
        val_f = b_tensor[k].item()
        # 偏置缩放应为 Input_Scale(1) * Weight_Scale(128)
        # 这里为了配合后续较大的 QUANT_SHIFT，采用 128*128
        val_i = int(round(val_f * (SCALE_FACTOR * SCALE_FACTOR)))
        np_bias[k] = val_i
        bias_hex_lines.append(to_hex(val_i, 32))

    with open(os.path.join(CONV1_DIR, "conv1_bias.hex"), "w") as f:
        f.write("\n".join(bias_hex_lines))

    # ---------------------------------------------------------
    # 3. 导出输入图像 (生成 0-255 Ramp Pattern)
    # ---------------------------------------------------------
    print("--- 3. Exporting Input Image ---")
    img_np = np.zeros((28, 28), dtype=np.int32)
    img_hex_lines = []
    for y in range(28):
        for x in range(28):
            val = (y * 28 + x) % 256
            img_np[y, x] = val
            img_hex_lines.append(to_hex(val, 8))

    with open(os.path.join(CONV1_DIR, "input_image.hex"), "w") as f:
        f.write("\n".join(img_hex_lines))

    # ---------------------------------------------------------
    # 4. Golden Model 仿真 (核心：对齐硬件 signed 逻辑)
    # ---------------------------------------------------------
    print("--- 4. Running Golden Model Simulation ---")

    # 【对齐 1】：硬件读取 din_north 时是 signed [7:0]
    # 我们必须将 img_np 中的 128-255 映射为 -128 到 -1
    img_signed = img_np.copy().astype(np.int32)
    img_signed[img_signed > 127] -= 256

    # Padding: 28x28 -> 32x32
    padded_img = np.pad(img_signed, ((2, 2), (2, 2)), 'constant', constant_values=0)

    conv_out = np.zeros((28, 28, K), dtype=np.int32)
    for k in range(K):
        for r in range(28):
            for c in range(28):
                # 提取 5x5 窗口
                window = padded_img[r:r+5, c:c+5]
                # 计算卷积
                mac = np.sum(window * np_weights[k])
                # PPU: Add Bias -> ReLU -> Shift
                val = mac + np_bias[k]

                # 【对齐 2】：根据硬件 PPU 顺序模拟
                val = max(0, val)            # ReLU
                val = val >> QUANT_SHIFT     # 右移量化

                conv_out[r, c, k] = saturate_int8(val)

    # Max Pooling 28x28 -> 14x14
    pool_out = np.zeros((14, 14, K), dtype=np.int8)
    for k in range(K):
        for r in range(14):
            for c in range(14):
                window = conv_out[r*2:r*2+2, c*2:c*2+2, k]
                pool_out[r, c, k] = np.max(window)

    # ---------------------------------------------------------
    # 5. 导出结果 (用于 RTL 比对)
    # ---------------------------------------------------------
    print("--- 5. Exporting Simulation Results ---")
    sim_hex_lines = []
    for r in range(14):
        for c in range(14):
            line_val = 0
            for k in range(K):
                # 将 6 个通道拼接为 48-bit
                byte_val = int(pool_out[r, c, k]) & 0xFF
                line_val |= (byte_val << (k * 8))
            sim_hex_lines.append(f"{line_val:012x}")

    with open(os.path.join(CONV1_DIR, "conv1_ofmap.hex"), "w") as f:
        f.write("\n".join(sim_hex_lines))
    with open(os.path.join(CONV2_DIR, "conv2_ifmap.hex"), "w") as f:
        f.write("\n".join(sim_hex_lines))

    print(f"\n✅ All process completed. Files in {CONV1_DIR}")

if __name__ == "__main__":
    main()

```

### export_conv2.py
```python
'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Array)
 @Date: 2026-04-02
 @Description: 1. 导出 Conv2 权重 (128-bit) 与 偏置 (32-bit)。
               2. 加载 Pool1 输出 (conv2_ifmap.hex)，确保符号位对齐。
               3. 运行 3D 卷积 Golden Model (ReLU -> Shift 顺序)。
'''
import torch
import numpy as np
import os
import sys

# ==================== 1. 配置区域 ====================
SCALE_W = 128.0
SCALE_B = 128.0 * 128.0
QUANT_SHIFT = 8
KERNEL_SIZE = 5
IN_CHANNELS = 6
OUT_CHANNELS = 16
INPUT_H, INPUT_W = 14, 14

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

OUTPUT_DIR = "../../../hardware/rtl/init_files/conv2"
IFMAP_FILE = os.path.join(OUTPUT_DIR, "conv2_ifmap.hex")

if not os.path.exists(OUTPUT_DIR):
    os.makedirs(OUTPUT_DIR)

# ==================== 2. 辅助函数 ====================
def hex2signed(val, bits):
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def to_hex(val, width):
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

# ==================== 3. 主逻辑 ====================
def export_conv2():
    print("--- 1. Loading Model & Input Data ---")

    # 安全加载模型
    weights_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    try:
        # 加入 weights_only=True 消除警告
        state_dict = torch.load(weights_path, map_location='cpu', weights_only=True)
        # Conv2 在 features.3
        w = state_dict['features.3.weight'].numpy() # [16, 6, 5, 5]
        b = state_dict['features.3.bias'].numpy()   # [16]
        print(f"Loaded weights from: {weights_path}")
    except Exception as e:
        print(f"Warning: Loading failed ({e}), using random weights.")
        w = np.random.randn(16, 6, 5, 5)
        b = np.random.randn(16)

    # 加载输入特征图 (14x14x6)，并处理有符号符号位
    ifmap = np.zeros((INPUT_H, INPUT_W, IN_CHANNELS), dtype=np.int32)
    if os.path.exists(IFMAP_FILE):
        with open(IFMAP_FILE, 'r') as f:
            lines = [l.strip() for l in f if l.strip()]
            for idx, line in enumerate(lines):
                r, c = idx // INPUT_W, idx % INPUT_W
                val = int(line, 16)
                for ic in range(IN_CHANNELS):
                    # 从 48-bit hex 中提取每个通道的 8-bit
                    byte = (val >> (ic * 8)) & 0xFF
                    ifmap[r, c, ic] = hex2signed(byte, 8)
        print(f"Loaded Input: {IFMAP_FILE}")
    else:
        print(f"Error: {IFMAP_FILE} missing! Run export_conv1.py first.")
        return

    # --- 2. 导出权重与偏置 ---
    print("--- 2. Exporting Constants ---")
    # 权重布局：150行 (IC * KH * KW)，每行 128-bit (OC15..OC0)
    weight_hex = []
    np_w = np.zeros((OUT_CHANNELS, IN_CHANNELS, 5, 5), dtype=np.int32)

    for ic in range(IN_CHANNELS):
        for r in range(5):
            for s in range(5):
                line_val = 0
                for oc in range(OUT_CHANNELS):
                    fixed_w = int(round(w[oc, ic, r, s] * SCALE_W))
                    fixed_w = max(min(fixed_w, 127), -128)
                    np_w[oc, ic, r, s] = fixed_w
                    # 拼接 16 个 OC 成为 128-bit
                    line_val |= ((fixed_w & 0xFF) << (oc * 8))
                weight_hex.append(f"{line_val:032x}")

    with open(os.path.join(OUTPUT_DIR, "conv2_weights.hex"), "w") as f:
        f.write("\n".join(weight_hex))

    # 偏置：16行 (对应 16 个 OC)，每行 32-bit
    bias_hex = []
    np_b = np.zeros(OUT_CHANNELS, dtype=np.int32)
    for oc in range(OUT_CHANNELS):
        fixed_b = int(round(b[oc] * SCALE_B))
        np_b[oc] = fixed_b
        bias_hex.append(to_hex(fixed_b, 32))

    with open(os.path.join(OUTPUT_DIR, "conv2_bias.hex"), "w") as f:
        f.write("\n".join(bias_hex))

    # --- 3. Golden Model 仿真 (3D Conv) ---
    print("--- 3. Running Golden Model Simulation ---")
    out_h, out_w = INPUT_H - KERNEL_SIZE + 1, INPUT_W - KERNEL_SIZE + 1 # 10x10
    conv_res = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)

    for oc in range(OUT_CHANNELS):
        for r in range(out_h):
            for c in range(out_w):
                # 3D 卷积累加：[5, 5, 6] 区域与 [5, 5, 6] 卷积核做点积
                region = ifmap[r:r+5, c:c+5, :]       # 输入窗口
                kernel = np_w[oc].transpose(1, 2, 0) # 对应输出通道的权重
                mac = np.sum(region * kernel)

                # PPU 处理: Bias -> ReLU -> Shift
                val = mac + np_b[oc]
                val = max(0, val)          # ReLU
                val = val >> QUANT_SHIFT   # 量化右移
                conv_res[r, c, oc] = saturate_int8(val)

    # Max Pooling 10x10 -> 5x5
    pool_res = np.zeros((5, 5, OUT_CHANNELS), dtype=np.int8)
    for oc in range(OUT_CHANNELS):
        for r in range(5):
            for c in range(5):
                window = conv_res[r*2:r*2+2, c*2:c*2+2, oc]
                pool_res[r, c, oc] = np.max(window)

    # --- 4. 导出仿真结果 ---
    print("--- 4. Exporting Results ---")
    # 供 FC 层使用的 Hex (每行 16通道拼接, 128-bit)
    sim_hex = []
    for r in range(5):
        for c in range(5):
            line_val = 0
            for oc in range(OUT_CHANNELS):
                line_val |= ((int(pool_res[r, c, oc]) & 0xFF) << (oc * 8))
            sim_hex.append(f"{line_val:032x}")

    with open(os.path.join(OUTPUT_DIR, "conv2_ofmap.hex"), "w") as f:
        f.write("\n".join(sim_hex))


    print(f"\n✅ All process completed. Files in {OUTPUT_DIR}")

if __name__ == "__main__":
    export_conv2()

```

### export_fc.py
```python

'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Array)
 @Date: 2026-04-02
 @Description: 1. 加载并展平 Conv2 输出 (Pool2)。
               2. 导出 FC1/2/3 权重 (128-bit packed) 与 偏置 (32-bit)。
               3. 运行 FC Golden Model 仿真 (对齐 PPU 逻辑)。
'''
import torch
import torch.nn as nn
import numpy as np
import os
import sys

# ==================== 1. 配置区域 ====================
SCALE_W = 128.0
SCALE_B = 128.0 * 128.0
QUANT_SHIFT = 8

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

CONV2_DIR = "../../../hardware/rtl/init_files/conv2"
FC_DIR    = "../../../hardware/rtl/init_files/fc"
CONV2_OFMAP_FILE = os.path.join(CONV2_DIR, "conv2_ofmap.hex")

if not os.path.exists(FC_DIR):
    os.makedirs(FC_DIR)

# ==================== 2. 辅助函数 ====================
def hex2signed(val, bits=8):
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def to_hex(val, width):
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    return max(min(int(val), 127), -128)

# ==================== 3. 数据处理逻辑 ====================
def load_and_flatten_conv2():
    print("--- 1. Parsing Conv2 OFMap (Pool2) & Flattening ---")
    # conv2_ofmap.hex 有 25 行，每行 16 个通道
    # 建立 [16, 5, 5] 矩阵以便匹配 PyTorch Flatten 顺序 (C, H, W)
    pool2_tensor = np.zeros((16, 5, 5), dtype=np.int32)

    if not os.path.exists(CONV2_OFMAP_FILE):
        raise FileNotFoundError(f"Missing input file: {CONV2_OFMAP_FILE}")

    with open(CONV2_OFMAP_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for idx, line in enumerate(lines):
            r, c = idx // 5, idx % 5
            val = int(line, 16)
            for ch in range(16):
                # 提取 8-bit 并转为有符号数
                byte = (val >> (ch * 8)) & 0xFF
                pool2_tensor[ch, r, c] = hex2signed(byte, 8)

    # PyTorch 默认 Flatten 顺序为 (C, H, W) -> [400]
    flattened = pool2_tensor.flatten()

    # 导出硬件测试激励
    with open(os.path.join(FC_DIR, "fc1_ifmap.hex"), 'w') as f:
        for val in flattened:
            f.write(to_hex(val, 8) + "\n")

    print(f"   -> fc1_ifmap.hex generated ({len(flattened)} elements).")
    return flattened

def export_fc_and_sim(name, weight, bias, input_data, output_dir, has_relu=True):
    """
    导出 FC 权重/偏置，并计算 Golden 输出
    """
    out_feat, in_feat = weight.shape
    # 硬件每拍处理 16 个 OC (Output Channels)
    num_groups = (out_feat + 15) // 16
    total_out_padded = num_groups * 16

    print(f"--- Processing {name.upper()} ({out_feat}x{in_feat}) ---")

    # 1. 导出硬件权重 (128-bit packed: OC15...OC0)
    weight_hex = []
    np_w = np.zeros((total_out_padded, in_feat), dtype=np.int32)
    for g in range(num_groups):
        for i in range(in_feat):
            line_val = 0
            for k in range(16):
                oc = g * 16 + k
                if oc < out_feat:
                    val_f = weight[oc, i].item()
                    val_i = to_fixed_val = max(min(int(round(val_f * SCALE_W)), 127), -128)
                    np_w[oc, i] = val_i
                    line_val |= ((val_i & 0xFF) << (k * 8))
            weight_hex.append(f"{line_val:032x}")

    with open(os.path.join(output_dir, f"{name}_weights.hex"), 'w') as f:
        f.write("\n".join(weight_hex))

    # 2. 导出硬件偏置 (32-bit)
    bias_hex = []
    np_b = np.zeros(total_out_padded, dtype=np.int32)
    for i in range(total_out_padded):
        if i < out_feat:
            val_i = int(round(bias[i].item() * SCALE_B))
            np_b[i] = val_i
            bias_hex.append(to_hex(val_i, 32))
        else:
            bias_hex.append("00000000")

    with open(os.path.join(output_dir, f"{name}_bias.hex"), 'w') as f:
        f.write("\n".join(bias_hex))

    # 3. Golden Model 仿真 (Matrix-Vector Multiply)
    # 硬件计算时，input_data 已经是 signed int8
    res = np.dot(np_w[:out_feat, :], input_data) + np_b[:out_feat]

    # 对齐 PPU 逻辑: ReLU -> Shift -> Saturate
    if has_relu:
        res = np.maximum(0, res)

    # 量化与饱和
    res_quant = np.array([saturate_int8(v >> QUANT_SHIFT) for v in res], dtype=np.int8)

    # 导出结果
    with open(os.path.join(output_dir, f"{name}_ofmap.hex"), 'w') as f:
        for v in res_quant:
            f.write(to_hex(v, 8) + "\n")

    print(f"   -> {name}_weights, bias, ofmap files generated.")
    return res_quant

# ==================== 4. 主流程 ====================
def main():
    # 1. 加载模型
    from LeNet5 import LeNet5
    device = torch.device('cpu')
    model = LeNet5()

    weights_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    if os.path.exists(weights_path):
        # 增加 weights_only=True 消除安全警告
        model.load_state_dict(torch.load(weights_path, map_location=device, weights_only=True))
        print(f"Loaded weights from {weights_path}")
    else:
        print("Warning: weights not found, using random.")

    model.eval()

    # 2. 获取输入特征 (Flattened Pool2)
    fc1_in = load_and_flatten_conv2()

    # 3. FC1 (120x400) - classifier[1] 是 Linear 层
    fc1_out = export_fc_and_sim("fc1", model.classifier[1].weight.data,
                                model.classifier[1].bias.data, fc1_in, FC_DIR)

    # 4. FC2 (84x120) - classifier[3] 是 Linear 层
    fc2_out = export_fc_and_sim("fc2", model.classifier[3].weight.data,
                                model.classifier[3].bias.data, fc1_out, FC_DIR)

    # 5. FC3 (10x84) - classifier[5] 是 Linear 层 (无 ReLU)
    fc3_out = export_fc_and_sim("fc3", model.classifier[5].weight.data,
                                model.classifier[5].bias.data, fc2_out, FC_DIR, has_relu=False)

    # 最终预测结果验证
    prediction = np.argmax(fc3_out)
    print(f"\n✅ All process completed.")
    print(f"Final Prediction: {prediction}")
    print(f"FC3 output values: {fc3_out}")

if __name__ == "__main__":
    main()

```

### BUG
    还存在一个致命 BUG，虽然当前数据通路通了，但是目前在文件  tb_conv1_ofmap.hex 中，写出来的数据总是全是 x，但是当我查看 verdi 的时候，发现数据确实是写回了 L2 Memory OFMAP Buffer的，目前感觉有可能是是这个 pooling 和 它的返回存在重大配合问题。
