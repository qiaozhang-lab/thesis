`timescale 1ns/1ps

module tb_csu_l1_sync_ctrl;

    // =========================================================
    // 1. 全局信号与时钟
    // =========================================================
    logic               clk;
    logic               rst_n;
    always #5 clk = ~clk; // 100MHz

    localparam IN_W       = 28;
    localparam IN_H       = 28;
    localparam PAD        = 2;
    localparam PAD_W      = IN_W + 2*PAD;
    localparam PAD_H      = IN_H + 2*PAD;
    localparam K_SIZE     = 5;
    localparam ARRAY_SIZE = 16;
    localparam ARRAY_H    = 16;
    localparam ARRAY_W    = 16;
    localparam INT_W      = 8;
    localparam ACC_W      = 32;

    localparam L1_B_W     = 16;
    localparam L1_W_W     = 16;
    localparam L1_I_W     = 23;

    logic[INT_W-1:0]    host_image[0:IN_H*IN_W-1];
    logic[INT_W-1:0]    host_padded_img [0:PAD_H-1][0:PAD_W-1];
    logic [47:0]        host_weights[0:24];
    logic[ACC_W-1:0]   host_bias       [0:5];

    logic               start_pulse_i, fc_mode_i, is_multi_input_channels_i, is_last_layer_compute_i, l1_switch_done_i;
    logic[ACC_W-1:0]    fc_cycles_num_i;
    logic [2:0]         kernel_w_i, kernel_h_i;
    logic[INT_W-1:0]    conv_multi_win_num_i;

    logic                           l2_bias_valid;
    logic signed[ACC_W-1:0]         l2_bias_data[0:L1_B_W-1];
    logic                           l2_weight_valid;
    logic signed[INT_W-1:0]         l2_weight_data[0:L1_W_W-1];
    logic                           l2_ifmap_valid;
    logic signed[INT_W-1:0]         l2_ifmap_data[0:L1_I_W-1];

    logic l1_bias_full, l1_bias_empty, l1_bias_pop;
    logic l1_weight_almost_full, l1_weight_empty, l1_weight_pop, l1_weight_reload;
    logic l1_ifmap_full, l1_ifmap_empty, l1_ifmap_pop, l1_ifmap_reload;
    logic conv_row_has_fed, conv_win_has_fed;
    logic [15:0] tb_ifmap_mask;

    logic compute_preload, compute_drain, compute_win_done, compute_wb_start, compute_wb_done, compute_done, csu_busy;
    logic final_valid_o;

    logic signed[ACC_W-1:0]  l1_bias_data    [ARRAY_H];
    logic                    l1_weight_valid [ARRAY_H];
    logic signed[INT_W-1:0]  l1_weight_data  [ARRAY_H];
    logic                    l1_ifmap_valid  [ARRAY_W];
    logic signed[INT_W-1:0]  l1_ifmap_data   [ARRAY_W];

    logic signed[INT_W-1:0]  final_data_o    [ARRAY_W];

    // =========================================================
    // 2. 模块例化
    // =========================================================
    csu_l1_sync_ctrl u_csu (
        .clk_i                     (clk), .rst_async_n_i             (rst_n),
        .start_pulse_i             (start_pulse_i), .fc_mode_i                 (fc_mode_i),
        .fc_cycles_num_i           (fc_cycles_num_i), .kernel_w_i                (kernel_w_i),
        .kernel_h_i                (kernel_h_i), .is_multi_input_channels_i (is_multi_input_channels_i),
        .conv_multi_win_num_i      (conv_multi_win_num_i), .is_last_layer_compute_i   (is_last_layer_compute_i),
        .l1_switch_done_i          (l1_switch_done_i), .l1_bias_empty_i           (l1_bias_empty),
        .l1_bias_full_i            (l1_bias_full), .l1_bias_pop_o             (l1_bias_pop),
        .l1_weight_empty_i         (l1_weight_empty), .l1_weight_pop_o           (l1_weight_pop),
        .l1_weight_reload_o        (l1_weight_reload), .l1_ifmap_empty_i          (l1_ifmap_empty),
        .l1_ifmap_pop_o            (l1_ifmap_pop), .l1_ifmap_reload_o         (l1_ifmap_reload),
        .conv_row_has_fed_i        (conv_row_has_fed), .conv_win_has_fed_i        (conv_win_has_fed),
        .compute_preload_o         (compute_preload), .compute_drain_o           (compute_drain),
        .compute_win_done_o        (compute_win_done), .compute_wb_start_o        (compute_wb_start),
        .compute_wb_done_i         (compute_wb_done), .compute_done_o            (compute_done), .busy_o(csu_busy)
    );

    l1memory_bias_buffer u_l1_bias (
        .clk_i(clk), .rst_async_n_i(rst_n), .l2_bias_valid_i(l2_bias_valid), .l2_bias_we_i(16'hFFFF),
        .l2_bias_data_i(l2_bias_data), .l1_bias_full_o(l1_bias_full), .l1_bias_empty_o(l1_bias_empty),
        .preload_pulse_i(l1_bias_pop), .preload_mask_i(16'h003F), .l1_bias_data_o(l1_bias_data)
    );

    l1memory_weight_buffer u_l1_weight (
        .clk_i(clk), .rst_async_n_i(rst_n), .fc_mode_i(fc_mode_i), .skew_en_i(1'b1), .reload_i(l1_weight_reload),
        .pop_i(l1_weight_pop), .l1_weight_mask_i(16'h003F), .l2_weight_valid_i(l2_weight_valid), .l2_weight_we_i(16'hFFFF),
        .l2_weight_data_i(l2_weight_data), .l1_weight_almost_full_o(l1_weight_almost_full), .l1_weight_empty_o(l1_weight_empty),
        .weight_valid_o(l1_weight_valid), .weight_data_o(l1_weight_data)
    );

    l1memory_ifmap_buffer u_l1_ifmap (
        .clk_i(clk), .rst_async_n_i(rst_n), .fc_mode_i(fc_mode_i), .skew_en_i(1'b1), .kernel_w_i(kernel_w_i),
        .kernel_h_i(kernel_h_i), .l1_ifmap_mask_i(tb_ifmap_mask), .pop_i(l1_ifmap_pop), .reload_i(l1_ifmap_reload),
        .is_multi_input_channels_i(1'b0), .conv_row_has_fed_o(conv_row_has_fed), .conv_win_has_fed_o(conv_win_has_fed),
        .l2_ifmap_valid_i(l2_ifmap_valid), .l2_ifmap_we_i(23'h7FFFFF), .l2_ifmap_data_i(l2_ifmap_data),
        .l1_ifmap_full_o(l1_ifmap_full), .l1_ifmap_empty_o(l1_ifmap_empty), .ifmap_valid_o(l1_ifmap_valid), .ifmap_data_o(l1_ifmap_data)
    );

    // 【重要】移除了池化相关的端口，直接输出 Deskew 后的 16 通道对齐数据
    compute_top u_compute_top (
        .clk_i(clk), .rst_async_n_i(rst_n), .fc_mode_i(fc_mode_i), .broadcast_feature_i('0), .has_relu_i(1'b1),
        .has_scale_i(1'b1), .shift_num_i(8'd8), .preload_i(compute_preload),
        .drain_en_i(compute_drain), .bias_i(l1_bias_data), .din_north_valid_i(l1_ifmap_valid), .din_north_ready_o(),
        .din_north_data_i(l1_ifmap_data), .din_west_valid_i(l1_weight_valid), .din_west_ready_o(),
        .din_west_data_i(l1_weight_data), .final_valid_o(final_valid_o), .final_data_o(final_data_o)
    );

    // =========================================================
    // 3. FSM 状态监控打印
    // =========================================================
    always @(posedge clk) begin
        if (rst_n && u_csu.state_curr !== u_csu.state_next) begin
            string state_str;
            case (u_csu.state_next)
                3'd0: state_str = "IDLE";
                3'd1: state_str = "RELOAD";
                3'd2: state_str = "WAIT_DATA";
                3'd3: state_str = "PRELOAD_PULSE";
                3'd4: state_str = "COMPUTE";
                3'd5: state_str = "SWITCH";
                3'd6: state_str = "DRAIN";
                3'd7: state_str = "WB";
                default: state_str = "UNKNOWN";
            endcase
            $display(">>> [%0t] CSU FSM Transition -> %s", $time, state_str);
        end
    end

    // =========================================================
    // 4. 数据预处理与初始化
    // =========================================================
    integer pr, pc;
    integer ty=0, tx=0;
    integer k_b, w_i, k_w, r_i, c_i;

    integer tile_idx, tile_w, tile_h, current_row;

    task apply_padding();
        for (pr=0; pr<PAD_H; pr++) begin
            for (pc=0; pc<PAD_W; pc++) begin
                if (pr >= PAD && pr < IN_H+PAD && pc >= PAD && pc < IN_W+PAD)
                    host_padded_img[pr][pc] = host_image[(pr-PAD)*IN_W + (pc-PAD)];
                else
                    host_padded_img[pr][pc] = 8'h00;
            end
        end
    endtask

    // =========================================================
    // 5. 核心测试激励：4-Tile 满图调度器 (终极事件驱动版)
    // =========================================================

    event tile_done; // 声明一个完成事件信号

    initial begin
        // 初始复位
        clk = 0; rst_n = 0; start_pulse_i = 0; compute_wb_done = 0;
        fc_mode_i = 0; kernel_w_i = K_SIZE; kernel_h_i = K_SIZE;
        fc_cycles_num_i = '0; conv_multi_win_num_i = '0;
        is_multi_input_channels_i = 0; is_last_layer_compute_i = 0; l1_switch_done_i = 1;
        l2_bias_valid = 0; l2_weight_valid = 0; l2_ifmap_valid = 0;

        $readmemh("../../hardware/rtl/init_files/conv1/input_image.hex", host_image);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_weights.hex", host_weights);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_bias.hex", host_bias);
        apply_padding();

        #30 rst_n = 1; #50;

        $display("==================================================");
        $display("[%0t] --- STARTING FULL 28x28 IMAGE (4 TILES) ---", $time);

        for (tile_idx = 0; tile_idx < 4; tile_idx++) begin
            case(tile_idx)
                // 根据 Tile 宽度动态控制掩码，彻底封死右侧 4 列的漏水！
                0: begin tx = 0;  ty = 0;  tile_w = 16; tile_h = 16; tb_ifmap_mask = 16'hFFFF; end
                1: begin tx = 16; ty = 0;  tile_w = 12; tile_h = 16; tb_ifmap_mask = 16'h0FFF; end
                2: begin tx = 0;  ty = 16; tile_w = 16; tile_h = 12; tb_ifmap_mask = 16'hFFFF; end
                3: begin tx = 16; ty = 16; tile_w = 12; tile_h = 12; tb_ifmap_mask = 16'h0FFF; end
            endcase

            $display(">>[%0t] Launching Tile %0d: OFMap[Y:%0d, X:%0d] Size[%0dx%0d]",
                      $time, tile_idx, ty, tx, tile_h, tile_w);

            is_last_layer_compute_i = 0;
            @(posedge clk); start_pulse_i <= 1;
            @(posedge clk); start_pulse_i <= 0;

            fork
                // 【Feeder 1: Bias】
                begin
                    for (int r1 = 0; r1 < tile_h; r1++) begin
                        l2_bias_valid <= 1;
                        for (int k_b_loc = 0; k_b_loc < 16; k_b_loc++)
                            l2_bias_data[k_b_loc] <= (k_b_loc < 6) ? host_bias[k_b_loc] : '0;
                        do begin @(posedge clk); end while (l1_bias_full);
                    end
                    l2_bias_valid <= 0;
                end

                // 【Feeder 2: Weight】
                begin
                    for (int r2 = 0; r2 < tile_h; r2++) begin
                        for (int w2 = 0; w2 < 25; w2++) begin
                            while (l1_weight_almost_full) begin
                                l2_weight_valid <= 0;
                                @(posedge clk);
                            end
                            l2_weight_valid <= 1;
                            for (int k_w_loc = 0; k_w_loc < 16; k_w_loc++)
                                l2_weight_data[k_w_loc] <= (k_w_loc < 6) ? host_weights[w2][k_w_loc*8 +: 8] : '0;
                            @(posedge clk);
                        end
                    end
                    l2_weight_valid <= 0;
                end

                // 【Feeder 3: IFMap】
                begin
                    for (int r3 = 0; r3 < tile_h + K_SIZE - 1; r3++) begin
                        l2_ifmap_valid <= 1;
                        for (int c3 = 0; c3 < 23; c3++) begin
                            if (c3 < tile_w + K_SIZE - 1 && (ty + r3) < PAD_H && (tx + c3) < PAD_W)
                                l2_ifmap_data[c3] <= host_padded_img[ty + r3][tx + c3];
                            else
                                l2_ifmap_data[c3] <= '0;
                        end
                        do begin @(posedge clk); end while (l1_ifmap_full);
                    end
                    l2_ifmap_valid <= 0;
                end

                // 【Feeder 4: 唯一的监工 Control】
                begin
                    for (int r4 = 0; r4 < tile_h; r4++) begin
                        is_last_layer_compute_i = (r4 == tile_h - 1);

                        wait(compute_wb_start);

                        // ===== 核心修复点：死死盯住排液输出，绝不提早截断 =====
                        wait(final_valid_o == 1'b1); // 等待 Deskew FIFO 开始吐第一拍数据
                        wait(final_valid_o == 1'b0); // 等待完全吐完（共16拍）

                        @(posedge clk);
                        compute_wb_done <= 1;
                        @(posedge clk);
                        compute_wb_done <= 0;
                        wait(!compute_wb_start);
                    end
                    -> tile_done;
                end
            join_none

            @tile_done;
            disable fork;
            l2_bias_valid   <= 0;
            l2_weight_valid <= 0;
            l2_ifmap_valid  <= 0;

            $display("[%0t] ✅ Tile %0d Compute Passed!", $time, tile_idx);
            #200;
        end
    end

    // =========================================================
    // 6. 3D 特征图捕获逻辑 (重构为阻塞赋值，增强鲁棒性)
    // =========================================================
    logic signed[INT_W-1:0] ofmap_mem [0:27][0:27][0:5];
    integer out_y_local = 0;
    integer beat_cnt    = 0;
    integer monitor_tile_idx = 0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_y_local      = 0;
            beat_cnt         = 0;
            monitor_tile_idx = 0;
        end else if (final_valid_o) begin
            automatic int cur_tx, cur_ty, cur_tw, cur_th;
            automatic int ch;

            // 1. 确定当前捕获区域
            case(monitor_tile_idx)
                0: begin cur_tx = 0;  cur_ty = 0;  cur_tw = 16; cur_th = 16; end
                1: begin cur_tx = 16; cur_ty = 0;  cur_tw = 12; cur_th = 16; end
                2: begin cur_tx = 0;  cur_ty = 16; cur_tw = 16; cur_th = 12; end
                3: begin cur_tx = 16; cur_ty = 16; cur_tw = 12; cur_th = 12; end
                default: begin cur_tx = 0; cur_ty = 0; cur_tw = 0; cur_th = 0; end
            endcase

            // 2. 写入特征图数据
            ch = 15 - beat_cnt;
            if (ch >= 0 && ch < 6) begin
                for (int x = 0; x < cur_tw; x++) begin
                    if ((cur_ty + out_y_local) < 28 && (cur_tx + x) < 28)
                        ofmap_mem[cur_ty + out_y_local][cur_tx + x][ch] = final_data_o[x];
                end
            end

            // 3. 计数逻辑 (使用阻塞赋值确保即时判断)
            if (beat_cnt == 15) begin
                beat_cnt = 0;
                if (out_y_local == cur_th - 1) begin
                    out_y_local = 0;
                    $display(">>> [%0t] Monitor: Tile %0d data captured (Target Y index reached %0d).", $time, monitor_tile_idx, cur_ty + cur_th - 1);
                    monitor_tile_idx = monitor_tile_idx + 1;
                end else begin
                    out_y_local = out_y_local + 1;
                end
            end else begin
                beat_cnt = beat_cnt + 1;
            end
        end
    end

    // =========================================================
    // 7. 自动文件导出逻辑 (添加安全退出保护)
    // =========================================================
    integer out_file;
    integer fy, fx, fc;

    initial begin
        // 增加一个安全监视器：如果硬件算完了 1ms 后 Monitor 还没收完，强制结束
        fork
            begin
                wait(monitor_tile_idx == 4);
            end
            begin
                wait(tile_idx == 4); // Section 5 的循环变量
                #20000; // 等待 20us 排液时间
                if (monitor_tile_idx < 4) begin
                    $display("⚠️ Warning: Monitor timed out! Only %0d tiles captured. Forcing dump...", monitor_tile_idx);
                end
            end
        join_any

        #1000;
        $display("==================================================");
        $display("[%0t] 🌟 EXPORTING OFMAP... (Current Monitor Tile Index: %0d)", $time, monitor_tile_idx);

        out_file = $fopen("rtl_conv1_golden_out.txt", "w");
        if (out_file) begin
            for (fc = 0; fc < 6; fc++) begin
                $fwrite(out_file, "Channel %0d:\n", fc);
                for (fy = 0; fy < 28; fy++) begin
                    for (fx = 0; fx < 28; fx++) begin
                        $fwrite(out_file, "%4d ", ofmap_mem[fy][fx][fc]);
                    end
                    $fwrite(out_file, "\n");
                end
                $fwrite(out_file, "\n");
            end
            $fclose(out_file);
            $display("✅ Success: rtl_conv1_golden_out.txt generated.");
        end else begin
            $display("❌ Error: File open failed!");
        end

        $display("==================================================");
        #100;
        $finish;
    end

endmodule
