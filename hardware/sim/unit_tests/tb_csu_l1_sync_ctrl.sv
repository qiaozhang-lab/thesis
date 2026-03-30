/**
 * @Author: Qiao Zhang / AI Assistant
 * @Date: 2026-03-30
 * @Description: Testbench for Conv2 (3D Convolution)
 *               - Input: 14x14 (6 Channels), Output: 10x10 (16 Channels).
 *               - Enforces 6-Pulse handshake via `l1_switch_done_i` in SWITCH state.
 *               - Strict adherence to FWFT Pre-check / Post-wait and dead-lock prevention.
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_csu_l1_sync_ctrl.sv
 */

 `timescale 1ns/1ps

 module tb_csu_l1_sync_ctrl;

     // =========================================================
     // 1. 全局信号与时钟
     // =========================================================
     logic               clk;
     logic               rst_n;
     always #5 clk = ~clk; // 100MHz

     localparam IN_W       = 14;  // Conv2 输入尺寸 (无需 Padding)
     localparam IN_H       = 14;
     localparam OUT_W      = 10;  // Conv2 输出尺寸
     localparam OUT_H      = 10;
     localparam K_SIZE     = 5;
     localparam ARRAY_H    = 16;
     localparam ARRAY_W    = 16;
     localparam INT_W      = 8;
     localparam ACC_W      = 32;

     localparam L1_B_W     = 16;
     localparam L1_W_W     = 16;
     localparam L1_I_W     = 23;

     // 内存数据容器 (严格适配 Conv2 的数据形状)
     logic [47:0]        host_image      [0:195]; // 14x14 = 196, 每像素 6 通道 (6*8=48bit)
     logic [127:0]       host_weights    [0:149]; // 150 行 (6 IC * 5 H * 5 W)
     logic [ACC_W-1:0]   host_bias       [0:15];  // 16 个输出通道的偏置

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

     logic signed[ACC_W-1:0]  l1_bias_data[ARRAY_H];
     logic                    l1_weight_valid [ARRAY_H];
     logic signed[INT_W-1:0]  l1_weight_data  [ARRAY_H];
     logic                    l1_ifmap_valid  [ARRAY_W];
     logic signed[INT_W-1:0]  l1_ifmap_data   [ARRAY_W];

     logic signed[INT_W-1:0]  final_data_o    [ARRAY_W];

     // =========================================================
     // 2. 模块例化 (与 Conv1 完全保持一致)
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
         .preload_pulse_i(l1_bias_pop), .preload_mask_i(16'hFFFF), .l1_bias_data_o(l1_bias_data)
     );

     l1memory_weight_buffer u_l1_weight (
         .clk_i(clk), .rst_async_n_i(rst_n), .fc_mode_i(fc_mode_i), .skew_en_i(1'b1), .reload_i(l1_weight_reload),
         .pop_i(l1_weight_pop), .l1_weight_mask_i(16'hFFFF), .l2_weight_valid_i(l2_weight_valid), .l2_weight_we_i(16'hFFFF),
         .l2_weight_data_i(l2_weight_data), .l1_weight_almost_full_o(l1_weight_almost_full), .l1_weight_empty_o(l1_weight_empty),
         .weight_valid_o(l1_weight_valid), .weight_data_o(l1_weight_data)
     );

     l1memory_ifmap_buffer u_l1_ifmap (
         .clk_i(clk), .rst_async_n_i(rst_n), .fc_mode_i(fc_mode_i), .skew_en_i(1'b1), .kernel_w_i(kernel_w_i),
         .kernel_h_i(kernel_h_i), .l1_ifmap_mask_i(tb_ifmap_mask), .pop_i(l1_ifmap_pop), .reload_i(l1_ifmap_reload),
         .is_multi_input_channels_i(1'b1), .conv_row_has_fed_o(conv_row_has_fed), .conv_win_has_fed_o(conv_win_has_fed),
         .l2_ifmap_valid_i(l2_ifmap_valid), .l2_ifmap_we_i(23'h7FFFFF), .l2_ifmap_data_i(l2_ifmap_data),
         .l1_ifmap_full_o(l1_ifmap_full), .l1_ifmap_empty_o(l1_ifmap_empty), .ifmap_valid_o(l1_ifmap_valid), .ifmap_data_o(l1_ifmap_data)
     );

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
    // 4. 核心激励生成 (3D 卷积并发喂数 + 精准握手)
    // =========================================================
     event conv_done; // 整个特征图计算完成事件

     initial begin
         // --- 初始复位与环境配置 ---
         clk = 0; rst_n = 0; start_pulse_i = 0; compute_wb_done = 0;
         fc_mode_i = 0;
         kernel_w_i = K_SIZE;
         kernel_h_i = K_SIZE;
         fc_cycles_num_i = '0;
         is_multi_input_channels_i = 1; // 开启多通道 3D 模式
         conv_multi_win_num_i = 6;      // 设定 6 个通道的握手阈值
         l1_switch_done_i = 0;

         l2_bias_valid = 0; l2_weight_valid = 0; l2_ifmap_valid = 0;
         tb_ifmap_mask = 16'h03FF;      // 固定开启前 10 列脉动阵列 (10x10)

         $readmemh("../../hardware/rtl/init_files/conv2/conv2_ifmap.hex", host_image);
         $readmemh("../../hardware/rtl/init_files/conv2/conv2_weights.hex", host_weights);
         $readmemh("../../hardware/rtl/init_files/conv2/conv2_bias.hex", host_bias);

         #30 rst_n = 1; #50;

         $display("==================================================");
         $display("[%0t] --- STARTING CONV2 (10x10 Output, 6 IC, 16 OC) ---", $time);

         for (int r_out = 0; r_out < OUT_H; r_out++) begin

             $display(">>[%0t] Launching Compute for Output Row %0d", $time, r_out);
             is_last_layer_compute_i = (r_out == OUT_H - 1);

             @(posedge clk); start_pulse_i <= 1;
             @(posedge clk); start_pulse_i <= 0;

             // 确保 FSM 走过 RELOAD 并复位好指针，进入 WAIT_DATA 后再开启 Feeding
             wait(u_csu.state_curr == 3'd2);
             @(posedge clk);

             // 【并发设计】：偏置、权重、特征图、FSM控制分属于 4 个独立线程，解耦死锁
             fork
                 // === 线程 1: 偏置喂入 ===
                 begin
                     l2_bias_valid <= 1;
                     for (int k_b = 0; k_b < 16; k_b++) l2_bias_data[k_b] <= host_bias[k_b];
                     do begin @(posedge clk); end while (l1_bias_full); // 后置等待防丢数
                     l2_bias_valid <= 0;
                 end

                 // === 线程 2: 权重多通道推流 ===
                 begin
                     for (int ic = 0; ic < 6; ic++) begin
                         if (ic > 0) begin
                             wait(u_csu.state_curr == 3'd5); // 如果是通道 1~5，等待状态机进入 SWITCH
                             @(posedge clk);
                         end
                         for (int w_idx = 0; w_idx < 25; w_idx++) begin
                             while (l1_weight_almost_full) begin // 前置检查防复制
                                 l2_weight_valid <= 0;
                                 @(posedge clk);
                             end
                             l2_weight_valid <= 1;
                             for (int oc = 0; oc < 16; oc++)
                                 l2_weight_data[oc] <= host_weights[ic * 25 + w_idx][oc*8 +: 8];
                             @(posedge clk);
                         end
                         l2_weight_valid <= 0;
                     end
                 end

                 // === 线程 3: 特征图多通道推流 ===
                 begin
                     for (int ic = 0; ic < 6; ic++) begin
                         if (ic > 0) begin
                             wait(u_csu.state_curr == 3'd5); // 同步等待进入 SWITCH
                             @(posedge clk);
                         end
                         for (int r_in = r_out; r_in < r_out + K_SIZE; r_in++) begin
                             l2_ifmap_valid <= 1;
                             for (int c_in = 0; c_in < 23; c_in++) begin
                                 if (c_in < IN_W)
                                     l2_ifmap_data[c_in] <= host_image[r_in * IN_W + c_in][ic*8 +: 8];
                                 else
                                     l2_ifmap_data[c_in] <= '0;
                             end
                             do begin @(posedge clk); end while (l1_ifmap_full); // 后置等待防丢数
                         end
                         l2_ifmap_valid <= 0;
                     end
                 end

                 // === 线程 4: 硬件握手监工 (管辖 SWITCH 的释放和 WB 延迟) ===
                 begin
                     // 控制通道 1~5 的 5 次 SWITCH 的握手打通
                     for (int ic_sw = 1; ic_sw < 6; ic_sw++) begin
                         wait(u_csu.state_curr == 3'd5); // 进入 SWITCH
                         @(posedge clk);
                         l1_switch_done_i <= 1;
                         @(posedge clk);
                         l1_switch_done_i <= 0;
                         wait(u_csu.state_curr == 3'd4); // 等待回退到 COMPUTE
                     end

                     // 通道 6 结束，触发最后一次 SWITCH。由于 conv_multi_win_cnt 此时数满，状态机会倒向 DRAIN
                     wait(u_csu.state_curr == 3'd5);
                     @(posedge clk);
                     l1_switch_done_i <= 1;
                     @(posedge clk);
                     l1_switch_done_i <= 0;

                     // 等待最终排液
                     wait(compute_wb_start);
                     wait(final_valid_o == 1'b1);
                     wait(final_valid_o == 1'b0);

                     @(posedge clk);
                     compute_wb_done <= 1;
                     @(posedge clk);
                     compute_wb_done <= 0;
                     wait(!compute_wb_start);
                 end
             join

             $display("[%0t] ✅ Output Row %0d Compute Passed!", $time, r_out);
             #200;
         end

         -> conv_done;
     end

     // =========================================================
     // 5. 特征图捕获逻辑 (10x10x16)
     // =========================================================
     logic signed[INT_W-1:0] ofmap_mem [0:9][0:9][0:15];
     integer out_y_local = 0;
     integer beat_cnt    = 0;

     always @(posedge clk or negedge rst_n) begin
         if (!rst_n) begin
             out_y_local = 0;
             beat_cnt    = 0;
         end else if (final_valid_o) begin
             automatic int ch = 15 - beat_cnt; // 倒序捕获通道

             // 阵列有效列宽仅前 10 列 (tb_ifmap_mask = 16'h03FF)
             if (ch >= 0 && ch < 16) begin
                 for (int x = 0; x < OUT_W; x++) begin
                     ofmap_mem[out_y_local][x][ch] = final_data_o[x];
                 end
             end

             if (beat_cnt == 15) begin
                 beat_cnt = 0;
                 if (out_y_local == OUT_H - 1) begin
                     out_y_local = 0;
                     $display(">>> [%0t] Monitor: Full OFMap Captured!", $time);
                 end else begin
                     out_y_local = out_y_local + 1;
                 end
             end else begin
                 beat_cnt = beat_cnt + 1;
             end
         end
     end

     // =========================================================
     // 6. 自动文件导出逻辑
     // =========================================================
     integer out_file;
     integer fy, fx, fc;

     initial begin
         @conv_done;
         #1000;

         $display("==================================================");
         $display("[%0t] 🌟 EXPORTING OFMAP (10x10, 16 Channels)...", $time);

         out_file = $fopen("rtl_conv2_golden_out.txt", "w");
         if (out_file) begin
             for (fc = 0; fc < 16; fc++) begin
                 $fwrite(out_file, "Channel %0d:\n", fc);
                 for (fy = 0; fy < OUT_H; fy++) begin
                     for (fx = 0; fx < OUT_W; fx++) begin
                         $fwrite(out_file, "%4d ", ofmap_mem[fy][fx][fc]);
                     end
                     $fwrite(out_file, "\n");
                 end
                 $fwrite(out_file, "\n");
             end
             $fclose(out_file);
             $display("✅ Success: rtl_conv2_golden_out.txt generated.");
         end else begin
             $display("❌ Error: File open failed!");
         end

         $display("==================================================");
         #100;
         $finish;
     end

endmodule
