/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 15:02:48
 * @LastEditTime: 2026-04-03 09:20:40
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/sim/tb_core_top.sv
 */
`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_compute.sv"

module tb_core_top();

    // ====================================================================
    // 1. 基础时钟与复位
    // ====================================================================
    logic clk;
    logic rst_n;

    initial begin
        clk = 0; forever #5 clk = ~clk;
    end

    initial begin
        rst_n = 0; #50 rst_n = 1;
    end

    // ====================================================================
    // 2. 接口信号声明
    // ====================================================================
    logic        cpu_we;
    logic [6:0]  cpu_addr;
    logic [31:0] cpu_wdata;
    logic[31:0] cpu_rdata;

    logic        dma_ifmap_en;
    logic[L2_IFMAP_AW-1:0]   dma_ifmap_addr;
    logic signed[7:0]        dma_ifmap_wdata [23];

    logic        dma_wgt_en;
    logic [L2_WEIGHT_AW-1:0]  dma_wgt_addr;
    logic signed [7:0]        dma_wgt_wdata[16];

    logic        dma_bias_en;
    logic [3:0]  dma_bias_bank;
    logic [3:0]  dma_bias_addr;
    logic signed[31:0]       dma_bias_wdata;

    logic        dma_ext_ready;
    logic        dma_ext_valid;
    logic [31:0] dma_ext_addr;
    logic signed [7:0]        dma_ext_wdata[16];
    logic        irq;

    assign dma_ext_ready = 1'b1; // TB 始终准备好接收数据

    // ====================================================================
    // 3. 顶层核心实例化
    // ====================================================================
    core_top u_core (
        .clk_i(clk), .rst_async_n_i(rst_n),
        .cpu_we_i(cpu_we), .cpu_addr_i(cpu_addr), .cpu_wdata_i(cpu_wdata), .cpu_rdata_o(cpu_rdata),
        .dma_ifmap_en_i(dma_ifmap_en), .dma_ifmap_addr_i(dma_ifmap_addr), .dma_ifmap_wdata_i(dma_ifmap_wdata),
        .dma_wgt_en_i(dma_wgt_en), .dma_wgt_addr_i(dma_wgt_addr), .dma_wgt_wdata_i(dma_wgt_wdata),
        .dma_bias_en_i(dma_bias_en), .dma_bias_bank_i(dma_bias_bank), .dma_bias_addr_i(dma_bias_addr), .dma_bias_wdata_i(dma_bias_wdata),
        .dma_ext_ready_i(dma_ext_ready), .dma_ext_valid_o(dma_ext_valid), .dma_ext_addr_o(dma_ext_addr), .dma_ext_wdata_o(dma_ext_wdata),
        .has_relu_i(1'b1), .has_scale_i(1'b1),
        .irq_o(irq)
    );

    // ====================================================================
    // 4. 数据装载区与 Padding 处理
    // ====================================================================
    logic [7:0]  img_in     [0:28*28-1];
    logic [7:0]  padded_img [0:31][0:31]; // 编译器级别的 32x32 Padded 图

    logic [47:0] conv1_w[0:24];
    logic [31:0] conv1_b [0:5];

    initial begin
        // 载入 Python 导出的基础数据 (请确保路径一致)
        $readmemh("../../hardware/rtl/init_files/conv1/input_image.hex", img_in);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_weights.hex", conv1_w);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_bias.hex", conv1_b);

        // 模拟编译器行为：在发送给硬件前，在内存中补齐 Padding=2
        for(int i=0; i<32; i++) begin
            for(int j=0; j<32; j++) begin
                if(i>=2 && i<30 && j>=2 && j<30)
                    padded_img[i][j] = img_in[(i-2)*28 + (j-2)];
                else
                    padded_img[i][j] = 8'h00;
            end
        end
    end

    // ====================================================================
    // 5. 驱动 Tasks
    // ====================================================================
    task cpu_write(input [6:0] addr, input [31:0] data);
        @(posedge clk);
        cpu_we <= 1'b1; cpu_addr <= addr; cpu_wdata <= data;
        @(posedge clk);
        cpu_we <= 1'b0;
    endtask

    task load_wb_conv1();
        // 载入 25 拍权重 (每拍包含 6 个通道的数据)
        for (int i=0; i<25; i++) begin
            @(posedge clk); dma_wgt_en <= 1'b1; dma_wgt_addr <= i;
            for (int b=0; b<16; b++) dma_wgt_wdata[b] <= (b<6) ? conv1_w[i][b*8 +: 8] : 8'h00;
        end
        @(posedge clk); dma_wgt_en <= 1'b0;
        // 载入 6 个通道的偏置
        for (int b=0; b<6; b++) begin
            @(posedge clk); dma_bias_en <= 1'b1; dma_bias_bank <= b;
            dma_bias_addr <= 0; dma_bias_wdata <= conv1_b[b];
        end
        @(posedge clk); dma_bias_en <= 1'b0;
    endtask

    // 看门狗任务
    // 参数：超时时间（单位：ns/ps，取决于时间精度），超时后执行的语句
    task automatic watchdog(
        input time timeout,
        input string msg = "Watchdog timeout!"
    );
        fork
            begin
                #(timeout);
                $error("%s (timeout: %t)", msg, $time);
                $stop;  // 或 $finish，根据需求选择
            end
        join_none
    endtask
    // ====================================================================
    // 6. 核心：编译器视角的 4-Tile 切分调度引擎
    // ====================================================================
    int cur_tile_start_y, cur_tile_start_x; // 供 Monitor 定位使用
    int local_pool_row = 0;                 // 供 Monitor 定位使用
    int m_i; // 用于 Monitor 的静态循环变量
    // 增加一个静态信号中转站
    logic [15:0] static_y_val;
    logic ifmap_pp = 1'b0;

    task run_tile(
        input int start_out_y, input int num_out_y,
        input int start_out_x, input int num_out_x,
        input int start_in_y,  input int num_in_y,
        input int start_in_x,  input int num_in_x
    );
        logic compute_ifmap_sel;
        logic [31:0] cfg_14;
        // [修复 1]：根据当前 Tile 的输入宽度动态计算 L1 Buffer 掩码
        logic [22:0] current_col_mask;

        cur_tile_start_y = start_out_y;
        cur_tile_start_x = start_out_x;
        local_pool_row = 0;

        current_col_mask = (1 << (num_in_x)) - 1; // 完美产生对应的全 1 掩码

        $display("  -> Processing Tile (Out_X:%0d, Out_Y:%0d, W:%0d, H:%0d)...", start_out_x, start_out_y, num_out_x, num_out_y);

        // 1. DMA 按需装载 (注意写入 7'h14 时的组装)
        cfg_14 = 0;
        cfg_14[30:24] = current_col_mask[22:16];
        cfg_14[6]     = 1'b1;   // bias_sel
        cfg_14[5:4]   = 2'b00;  // dma_sel
        cfg_14[3:2]   = 2'b00;  // ofmap_sel
        cfg_14[1]     = 1'b1;   // wgt_sel
        cfg_14[0]     = ifmap_pp; // ifmap_sel (DMA加载给另外一边)
        cpu_write(7'h14, cfg_14);

        for (int r=0; r<num_in_y; r++) begin
            @(posedge clk); dma_ifmap_en <= 1'b1; dma_ifmap_addr <= r;
            for (int b=0; b<23; b++) begin
                if (b < num_in_x) dma_ifmap_wdata[b] <= padded_img[start_in_y + r][start_in_x + b];
                else dma_ifmap_wdata[b] <= 8'h00;
            end
        end
        @(posedge clk); dma_ifmap_en <= 1'b0;

        // 2. 动态配置掩码与 Tile 参数
        // 覆盖 tb main 块里的死值，为每个 Tile 量身定做掩码
        cpu_write(7'h10, {current_col_mask[15:0], 16'h003F});
        cpu_write(7'h50, {16'(num_out_x >> 1), 16'd6});
        cpu_write(7'h08, {16'(num_out_y), 16'd4});

        // 3. One-Shot 发射！
        compute_ifmap_sel = ~ifmap_pp;
        cfg_14[0] = compute_ifmap_sel;
        cpu_write(7'h14, cfg_14);

        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0111); // START 脉冲

        // 4. [最关键修复]：绝对不再用 wait(u_fsm.state_curr == 0) !!!
        // 必须死等直到所有 Pooling 和 DMA Export 彻底干完，发回 IRQ 中断
        wait(irq == 1'b1);
        @(posedge clk);
        // 清除中断锁存标志，防止死锁 (W1C 协议，写 1 清零位 [1] 和 [2])
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0); // 确保中断信号彻底掉下去，再进入下一个 Tile

        ifmap_pp = ~ifmap_pp;
    endtask

    // ====================================================================
    // 7. 流程调度主控
    // ====================================================================
    initial begin
        watchdog(100us, "DUT response timeout");
        cpu_we = 0; dma_ifmap_en = 0; dma_wgt_en = 0; dma_bias_en = 0;
        wait(rst_n == 1'b1);
        #100;
        $display("==================================================");
        $display("🚀 Padded 32x32 to 4-Tile HW Simulation Started");
        $display("==================================================");

        load_wb_conv1();

        // 静态参数配置
        cpu_write(7'h0C, 1);    // ic_num = 1
        cpu_write(7'h10, 32'hFFFF_003F); // row_mask (6 OC)
        cpu_write(7'h14, 32'h0F00_0000); // ifmap_col_mask
        cpu_write(7'h30, {8'd6, 8'd16, 8'd5, 8'd5}); // {tile_h(OC), tile_w, k_h, k_w}
        cpu_write(7'h3C, 25);   // win_fetch_len

        // -------------------------------------------------------------
        // 精确的 4 象限切分调度 (含 Halo)
        // -------------------------------------------------------------
        // Tile 0: 左上 (Out: W=0~15, H=0~15)
        // 需要输入: W=0~19 (20), H=0~19 (20)
        run_tile(0, 16, 0, 16, 0, 20, 0, 20);

        // Tile 1: 右上 (Out: W=16~27, H=0~15)
        // 需要输入: W=16~31 (16), H=0~19 (20)
        run_tile(0, 16, 16, 12, 0, 20, 16, 16);

        // Tile 2: 左下 (Out: W=0~15, H=16~27)
        // 需要输入: W=0~19 (20), H=16~31 (16)
        run_tile(16, 12, 0, 16, 16, 16, 0, 20);

        // Tile 3: 右下 (Out: W=16~27, H=16~27)
        // 需要输入: W=16~31 (16), H=16~31 (16)
        run_tile(16, 12, 16, 12, 16, 16, 16, 16);

        $display("==================================================");
        $display("✅ CONV1 Verification Complete. Exporting results...");

        // 导出结果以便与 Python 脚本完美 Diff
        export_results();

        $display("==================================================");
        $finish;
    end

    // ====================================================================
    // 8. 智能侦测器 (Monitor)与导出
    // ====================================================================
    logic signed [7:0] conv1_out[0:13][0:13][0:5]; // [H][W][C] = 14x14x6

    always @(posedge clk) begin
        if (u_core.u_csu.pool_valid_w) begin
            int oc      ;
            int act_col ;
            int act_row ;
            oc      = u_core.u_csu.pool_oc_idx;
            act_col = u_core.u_csu.cfg.activate_col;
            act_row = u_core.u_csu.cfg.activate_row;

            // 【修复关键】：使用外部声明的 m_i，避免自动变量错误
            for (m_i = 0; m_i < 8; m_i = m_i + 1) begin
                if (m_i < act_col) begin
                    int pool_x, pool_y;
                    pool_y = cur_tile_start_y / 2 + local_pool_row;
                    pool_x = cur_tile_start_x / 2 + m_i;
                    conv1_out[pool_y][pool_x][oc] = u_core.u_csu.pool_out_data_w[m_i];
                end
            end
            if (oc == act_row - 1) local_pool_row++;
        end
    end

    // 导出对齐验证的 HEX 文件
    task export_results();
        int fd;
        fd = $fopen("tb_conv1_ofmap.hex", "w");
        for (int r=0; r<14; r++) begin
            for (int c=0; c<14; c++) begin
                logic [47:0] pack_val;
                pack_val = 0;
                for (int k=0; k<6; k++) begin
                    // 按照 Python 的 48-bit 拼接方式 (CH5 .. CH0)
                    pack_val |= ({40'd0, conv1_out[r][c][k]} & 48'hFF) << (k*8);
                end
                $fdisplay(fd, "%012x", pack_val);
            end
        end
        $fclose(fd);
        $display("File generated: tb_conv1_ofmap.hex");
    endtask

endmodule
