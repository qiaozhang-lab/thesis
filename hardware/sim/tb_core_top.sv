/**
 * @Author: Qiao Zhang
 * @Description: Seamless NPU Top Testbench - Final Hardened Edition
 *               - 增加 DMA Target 强制同步，避免 Ping-Pong 残留
 *               - Monitor 增加 Active 坐标锁存器，消灭流水线异步覆盖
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
    logic[6:0]  cpu_addr;
    logic [31:0] cpu_wdata;
    logic[31:0] cpu_rdata;

    logic        dma_ifmap_en;
    logic[L2_IFMAP_AW-1:0]  dma_ifmap_addr;
    logic signed [7:0]       dma_ifmap_wdata [23];

    logic        dma_wgt_en;
    logic [L2_WEIGHT_AW-1:0] dma_wgt_addr;
    logic signed [7:0]       dma_wgt_wdata[16];

    logic        dma_bias_en;
    logic [3:0]  dma_bias_bank;
    logic [3:0]  dma_bias_addr;
    logic signed [31:0]      dma_bias_wdata;

    logic        dma_ext_ready;
    logic        dma_ext_valid;
    logic[31:0] dma_ext_addr;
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
    // 增强型状态变量锁存器 (隔离 CPU 快速步进与硬件慢速运算的冲突)
    // ====================================================================
    int   pending_start_y = 0;
    int   pending_start_x = 0;
    int   active_start_y  = 0;
    int   active_start_x  = 0;
    int   local_pool_row  = 0;
    logic is_conv2_phase  = 1'b0;

    logic [7:0]   img_in[0:28*28-1];
    logic [7:0]   padded_img[0:31][0:31];
    logic [47:0]  conv1_w[0:24];
    logic [31:0]  conv1_b [0:5];

    logic[127:0] conv2_w [0:149];
    logic[31:0]  conv2_b [0:15];

    logic signed [7:0] conv1_out[0:13][0:13][0:5];
    logic signed[7:0] conv2_out[0:4][0:4][0:15];

    initial begin
        $readmemh("../../hardware/rtl/init_files/conv1/input_image.hex", img_in);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_weights.hex", conv1_w);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_bias.hex", conv1_b);
        $readmemh("../../hardware/rtl/init_files/conv2/conv2_weights.hex", conv2_w);
        $readmemh("../../hardware/rtl/init_files/conv2/conv2_bias.hex", conv2_b);

        for(int i=0; i<32; i++) begin
            for(int j=0; j<32; j++) begin
                if(i>=2 && i<30 && j>=2 && j<30) padded_img[i][j] = img_in[(i-2)*28 + (j-2)];
                else padded_img[i][j] = 8'h00;
            end
        end
    end

    task static cpu_write(input [6:0] addr, input [31:0] data);
        @(posedge clk); cpu_we <= 1'b1; cpu_addr <= addr; cpu_wdata <= data;
        @(posedge clk); cpu_we <= 1'b0;
    endtask

    // 【新增】显式设置 DMA 写入目标 Bank，防止污染正在执行的通道
    task static set_dma_target(input logic wgt_sel, input logic bias_sel);
        logic [31:0] cfg_14;
        cfg_14 = 0;
        cfg_14[6] = bias_sel;
        cfg_14[1] = wgt_sel;
        cpu_write(7'h14, cfg_14);
        cpu_write(7'h00, 32'h0000_0100); // 仅触发 update_active
        @(posedge clk); @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);
    endtask

    task static dma_load_ifmap(input int start_in_y, input int start_in_x, input int num_in_y, input int num_in_x, input logic ping_pong);
        logic [31:0] cfg_14;
        int r, b;
        cfg_14 = 0; cfg_14[0] = ping_pong;
        cpu_write(7'h14, cfg_14);

        for (r=0; r<num_in_y; r++) begin
            @(posedge clk); dma_ifmap_en <= 1'b1; dma_ifmap_addr <= r[L2_IFMAP_AW-1:0];
            for (b=0; b<23; b++) begin
                if (b < num_in_x) dma_ifmap_wdata[b] <= padded_img[start_in_y + r][start_in_x + b];
                else dma_ifmap_wdata[b] <= 8'h00;
            end
        end
        @(posedge clk); dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start(input int num_out_y, input int num_out_x, input int num_in_x, input logic ping_pong);
        logic [31:0] cfg_14;
        logic [22:0] current_col_mask;
        current_col_mask = (1 << num_in_x) - 1;

        cpu_write(7'h10, {current_col_mask[15:0], 16'h003F});
        cpu_write(7'h50, {16'(num_out_x >> 1), 16'd6});
        cpu_write(7'h08, {16'(num_out_y), 16'd4});

        cfg_14 = 0;
        cfg_14[30:24] = current_col_mask[22:16];
        cfg_14[6]     = 1'b1;     // 读 Pong
        cfg_14[1]     = 1'b1;     // 读 Pong
        cfg_14[0]     = ~ping_pong;
        cpu_write(7'h14, cfg_14);

        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0111);
    endtask

    task static dma_load_conv2_row(input int out_y, input logic ping_pong);
        logic[31:0] cfg_14;
        int l2_addr;
        int ic, r, c;
        l2_addr = 0;
        cfg_14 = 0;
        cfg_14[0] = ping_pong;
        cpu_write(7'h14, cfg_14);

        for (ic = 0; ic < 6; ic = ic + 1) begin
            for (r = 0; r < 5; r = r + 1) begin
                int in_y ;
                in_y = out_y + r;
                @(posedge clk);
                dma_ifmap_en <= 1'b1;
                dma_ifmap_addr <= l2_addr[L2_IFMAP_AW-1:0];
                l2_addr = l2_addr + 1;
                for (c = 0; c < 23; c = c + 1) begin
                    if (c < 14) dma_ifmap_wdata[c] <= conv1_out[in_y][c][ic];
                    else        dma_ifmap_wdata[c] <= 8'h00;
                end
            end
        end
        @(posedge clk); dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start_conv2(input logic ping_pong);
        logic[31:0] cfg_14;
        cpu_write(7'h50, {16'd5, 16'd16});
        cpu_write(7'h08, {16'd1, 16'd1});

        cfg_14 = 0;
        cfg_14[6]   = 1'b0;       // 读 Ping
        cfg_14[1]   = 1'b0;       // 读 Ping
        cfg_14[0]   = ~ping_pong;
        cpu_write(7'h14, cfg_14);

        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0119);
    endtask

    initial begin
        int i, r, b;
        cpu_we = 0; dma_ifmap_en = 0; dma_wgt_en = 0; dma_bias_en = 0;
        wait(rst_n == 1'b1);
        #100;
        watchdog(1ms, "DUT response timeout");

        $display("==================================================");
        $display("🚀 Seamless CONV1 -> CONV2 Simulation Started");
        $display("==================================================");

        // ================= CONV1 Phase =================
        // 确保 DMA 写 Pong Bank (sel=0)
        set_dma_target(1'b0, 1'b0);

        for (i=0; i<25; i++) begin
            @(posedge clk); dma_wgt_en <= 1'b1; dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b=0; b<16; b++) dma_wgt_wdata[b] <= (b<6) ? conv1_w[i][b*8 +: 8] : 8'h00;
        end
        @(posedge clk); dma_wgt_en <= 1'b0;
        for (b=0; b<6; b++) begin
            @(posedge clk); dma_bias_en <= 1'b1; dma_bias_bank <= b[3:0]; dma_bias_addr <= 0; dma_bias_wdata <= conv1_b[b];
        end
        @(posedge clk); dma_bias_en <= 1'b0;

        cpu_write(7'h0C, 1);
        cpu_write(7'h30, {8'd6, 8'd16, 8'd5, 8'd5});
        cpu_write(7'h3C, 25);

        // 将 Pending 写入，Monitor 在 update_active 时才会抓取
        dma_load_ifmap(0, 0, 20, 20, 1'b0);
        pending_start_y = 0; pending_start_x = 0;
        config_and_start(16, 16, 20, 1'b0);

        dma_load_ifmap(0, 16, 20, 16, 1'b1);
        pending_start_y = 0; pending_start_x = 16;
        config_and_start(16, 12, 16, 1'b1);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        dma_load_ifmap(16, 0, 16, 20, 1'b0);
        pending_start_y = 16; pending_start_x = 0;
        config_and_start(12, 16, 20, 1'b0);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        dma_load_ifmap(16, 16, 16, 16, 1'b1);
        pending_start_y = 16; pending_start_x = 16;
        config_and_start(12, 12, 16, 1'b1);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        $display("✅ CONV1 Phase Done.");

        // ================= CONV2 Phase =================
        is_conv2_phase = 1'b1;

        // 切换 DMA 目标到 Ping (sel=1)，避免覆盖残存的流水线 Pong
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

        // ================== 修复后的严格同步 DAE 调度 ==================
        // 第一帧 (r=0)：写 Pong (1'b0), 计算读 Pong
        dma_load_conv2_row(0, 1'b0);
        pending_start_y = 0;
        config_and_start_conv2(1'b0);

        for (r = 1; r < 10; r = r + 1) begin
            logic current_pp;
            current_pp = (r % 2 == 1);

            // 【关键修复】：必须等待上一个 Tile 计算完全结束并抛出 IRQ！
            // 否则 CPU 的全速循环会导致 DMA 冲刷掉正在被阵列读取的 IFMap 数据
            wait(irq == 1'b1);
            @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

            // 等待硬件空闲后，再往备用 Bank 加载下一帧数据
            dma_load_conv2_row(r, current_pp);
            pending_start_y = r;
            config_and_start_conv2(current_pp);
        end

        // 扫尾等待最后一行完成
        wait(irq == 1'b1); @(posedge clk); cpu_write(7'h04, 32'h0000_0006); wait(irq == 1'b0);

        $display("✅ CONV2 Phase Done.");
        export_results();
        $finish;
    end

    // ====================================================================
    // 8. 智能监视器 (使用 Active 锁存屏障消除串台)
    // ====================================================================
    int m_i;
    always @(posedge clk) begin
        // 关键屏障：只有硬件正式启动下一帧时，才允许坐标更替，并重置池化计数器
        if (u_core.u_csu.update_active) begin
            active_start_y <= pending_start_y;
            active_start_x <= pending_start_x;
            local_pool_row <= 0;
        end

        if (u_core.u_csu.pool_valid_w) begin
            int oc, act_col, act_row;

            oc      = u_core.u_csu.pool_oc_idx;
            act_col = u_core.u_csu.cfg.activate_col;
            act_row = u_core.u_csu.cfg.activate_row;

            for (m_i = 0; m_i < 8; m_i = m_i + 1) begin
                if (m_i < act_col) begin
                    if (!is_conv2_phase) begin
                        int px, py;
                        py = active_start_y / 2 + local_pool_row;
                        px = active_start_x / 2 + m_i;
                        conv1_out[py][px][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end else begin
                        int py;
                        py = active_start_y / 2; // CONV2 高度除以2就是最终坐标
                        conv2_out[py][m_i][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end
                end
            end
            if (!is_conv2_phase && oc == act_row - 1) local_pool_row <= local_pool_row + 1;
        end
    end

    // 导出结果
    task static export_results();
        int fd1, fd2;
        int r, c, k;
        fd1 = $fopen("tb_conv1_ofmap.hex", "w");
        for (r=0; r<14; r++) begin
            for (c=0; c<14; c++) begin
                logic [47:0] p1 ;

                p1 = 0;
                for (k=0; k<6; k++) p1 |= ({40'd0, conv1_out[r][c][k]} & 48'hFF) << (k*8);
                $fdisplay(fd1, "%012x", p1);
            end
        end
        $fclose(fd1);

        fd2 = $fopen("tb_conv2_ofmap.hex", "w");
        for (r=0; r<5; r++) begin
            for (c=0; c<5; c++) begin
                logic [127:0] p2;

                p2 = 0;
                for (k=0; k<16; k++) p2 |= ({120'd0, conv2_out[r][c][k]} & 128'hFF) << (k*8);
                $fdisplay(fd2, "%032x", p2);
            end
        end
        $fclose(fd2);
    endtask

    task automatic watchdog(input time timeout, input string msg = "Watchdog timeout!");
        fork
            begin
                #(timeout);
                $error("%s (timeout: %t)", msg, $time);
                $stop;
            end
        join_none
    endtask
endmodule
