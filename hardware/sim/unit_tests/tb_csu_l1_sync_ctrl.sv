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
    logic signed[ACC_W-1:0]        l2_bias_data[0:L1_B_W-1];
    logic                           l2_weight_valid;
    logic signed[INT_W-1:0]         l2_weight_data[0:L1_W_W-1];
    logic                           l2_ifmap_valid;
    logic signed[INT_W-1:0]         l2_ifmap_data[0:L1_I_W-1];

    logic l1_bias_full, l1_bias_empty, l1_bias_pop;
    logic l1_weight_almost_full, l1_weight_empty, l1_weight_pop, l1_weight_reload;
    logic l1_ifmap_full, l1_ifmap_empty, l1_ifmap_pop, l1_ifmap_reload;
    logic conv_row_has_fed, conv_win_has_fed;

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
        .kernel_h_i(kernel_h_i), .l1_ifmap_mask_i(16'hFFFF), .pop_i(l1_ifmap_pop), .reload_i(l1_ifmap_reload),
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
    // 5. 核心测试激励：4-Tile 满图调度器
    // =========================================================
    initial begin
        clk = 0; rst_n = 0; start_pulse_i = 0; compute_wb_done = 0;
        fc_mode_i = 0; kernel_w_i = K_SIZE; kernel_h_i = K_SIZE;
        fc_cycles_num_i = '0; conv_multi_win_num_i = '0;
        is_multi_input_channels_i = 0; is_last_layer_compute_i = 0; l1_switch_done_i = 1;
        l2_bias_valid = 0; l2_weight_valid = 0; l2_ifmap_valid = 0;

        for (k_b=0; k_b<16; k_b++) begin l2_bias_data[k_b] = '0; l2_weight_data[k_b] = '0; end
        for (c_i=0; c_i<23; c_i++) l2_ifmap_data[c_i] = '0;

        $readmemh("../../hardware/rtl/init_files/input_image.hex", host_image);
        $readmemh("../../hardware/rtl/init_files/conv1_weights.hex", host_weights);
        $readmemh("../../hardware/rtl/init_files/conv1_bias.hex", host_bias);
        apply_padding();

        #30 rst_n = 1; #50;

        $display("==================================================");
        $display("[%0t] --- STARTING FULL 28x28 IMAGE (4 TILES) ---", $time);

        for (tile_idx = 0; tile_idx < 4; tile_idx++) begin
            // 划分 4 个区块 (支持零填充边界自适应)
            if (tile_idx == 0) begin tx = 0;  ty = 0;  tile_w = 16; tile_h = 16; end
            if (tile_idx == 1) begin tx = 16; ty = 0;  tile_w = 12; tile_h = 16; end
            if (tile_idx == 2) begin tx = 0;  ty = 16; tile_w = 16; tile_h = 12; end
            if (tile_idx == 3) begin tx = 16; ty = 16; tile_w = 12; tile_h = 12; end

            $display(">> [%0t] Launching Tile %0d: OFMap[Y:%0d~%0d, X:%0d~%0d]", $time, tile_idx, ty, ty+tile_h-1, tx, tx+tile_w-1);

            @(posedge clk); start_pulse_i <= 1;
            @(posedge clk); start_pulse_i <= 0;

            fork
                // 【Feeder 1: 连续推入偏置】
                begin
                    for (current_row = 0; current_row < tile_h; current_row++) begin
                        while (l1_bias_full) begin l2_bias_valid <= 0; @(posedge clk); end
                        l2_bias_valid <= 1;
                        for (k_b = 0; k_b < 16; k_b++) l2_bias_data[k_b] <= (k_b < 6) ? host_bias[k_b] : '0;
                        @(posedge clk);
                    end
                    l2_bias_valid <= 0;
                end

                // 【Feeder 2: 连续推入权重】
                begin
                    for (current_row = 0; current_row < tile_h; current_row++) begin
                        for (w_i = 0; w_i < 25; w_i++) begin
                            while (l1_weight_almost_full) begin l2_weight_valid <= 0; @(posedge clk); end
                            l2_weight_valid <= 1;
                            for (k_w = 0; k_w < 16; k_w++) l2_weight_data[k_w] <= (k_w < 6) ? host_weights[w_i][k_w*8 +: 8] : '0;
                            @(posedge clk);
                        end
                    end
                    l2_weight_valid <= 0;
                end

                // 【Feeder 3: 推入包含 Halo 的输入特征图】
                // 由于具有 backtracking 特性，只需推入 tile_h + K_SIZE - 1 行即可
                begin
                    for (r_i = 0; r_i < tile_h + K_SIZE - 1; r_i++) begin
                        while (l1_ifmap_full) begin l2_ifmap_valid <= 0; @(posedge clk); end
                        l2_ifmap_valid <= 1;
                        for (c_i = 0; c_i < 23; c_i++) begin
                            // 包含 Halo 区的横向裁剪与补 0 (tile_w + K_SIZE - 1)
                            if (c_i < tile_w + K_SIZE - 1 && (ty + r_i) < PAD_H && (tx + c_i) < PAD_W)
                                l2_ifmap_data[c_i] <= host_padded_img[ty + r_i][tx + c_i];
                            else
                                l2_ifmap_data[c_i] <= '0;
                        end
                        @(posedge clk);
                    end
                    l2_ifmap_valid <= 0;
                end

                // 【Feeder 4: 追踪并控制 CSU 换行与终结信号】
                begin
                    for (current_row = 0; current_row < tile_h; current_row++) begin
                        if (current_row == tile_h - 1) is_last_layer_compute_i = 1;
                        else is_last_layer_compute_i = 0;

                        wait(compute_wb_start);
                        #50; @(posedge clk); compute_wb_done <= 1;
                        @(posedge clk); compute_wb_done <= 0;

                        wait(!compute_wb_start); // 确保握手彻底结束
                    end
                end
            join

            $display("[%0t] ✅ Tile %0d Compute Passed!", $time, tile_idx);
            #100;
        end
    end

    // =========================================================
    // 6. 3D 特征图捕获与文件组装 (完美对齐 PyTorch Shape)
    // =========================================================
    logic signed[INT_W-1:0] ofmap_mem [0:27][0:27][0:5]; //[Y][X][C]

    integer out_tile_idx = 0;
    integer out_y_local  = 0;
    integer beat_cnt     = 0;
    integer current_tx, current_ty, current_tw, current_th;

    always @(posedge clk) begin
        if (rst_n && final_valid_o) begin
             // 16拍数据，通道逆序吐出 (Channel 15 -> 0)
            automatic integer ch;

            // 获取当前 Tile 的局部基址
            if (out_tile_idx == 0) begin current_tx = 0;  current_ty = 0;  current_tw = 16; current_th = 16; end
            if (out_tile_idx == 1) begin current_tx = 16; current_ty = 0;  current_tw = 12; current_th = 16; end
            if (out_tile_idx == 2) begin current_tx = 0;  current_ty = 16; current_tw = 16; current_th = 12; end
            if (out_tile_idx == 3) begin current_tx = 16; current_ty = 16; current_tw = 12; current_th = 12; end

            ch = 15 - beat_cnt;

            // 仅提取有效的 0~5 号输出通道
            if (ch < 6) begin
                for (int x_loc = 0; x_loc < current_tw; x_loc++) begin
                    ofmap_mem[current_ty + out_y_local][current_tx + x_loc][ch] = final_data_o[x_loc];
                end
            end

            // 更新状态机
            beat_cnt = beat_cnt + 1;
            if (beat_cnt == 16) begin
                beat_cnt = 0;
                out_y_local = out_y_local + 1;
                if (out_y_local == current_th) begin
                    out_y_local = 0;
                    out_tile_idx = out_tile_idx + 1;
                end
            end
        end
    end

    // =========================================================
    // 7. 写入 Golden 模型对比格式文件
    // =========================================================
    integer fy, fx, fc, out_file;

    initial begin
        wait(out_tile_idx == 4); // 等待所有分块均排液写回完成
        #200;
        $display("==================================================");
        $display("[%0t] 🌟 28x28 Full Image Computed! Dumping OFMap to File...", $time);

        out_file = $fopen("rtl_conv1_golden_out.txt", "w");
        $fwrite(out_file, "# Shape: 28x28x6\n");

        // 按照 PyTorch 通用打印格式[Channels, Height, Width] 录入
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
        $display("✅ Dump Complete. Please diff with your PyTorch script.");
        $finish;
    end

endmodule
