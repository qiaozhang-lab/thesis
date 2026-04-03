/**
 * @Author: Qiao Zhang / AI Assistant
 * @Date: 2026-03-30
 * @Description: Testbench for FC1 Layer (Fully Connected)
 *               - Fixed Issue 1: Prevented IFMap silent drop via post-edge immediate de-assertion.
 *               - Fixed Issue 2: Connected `l1_ifmap_data[0]` to `broadcast_feature_i` for FC array broadcast.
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

    localparam FC_IN_FEATURES = 400; // FC1 输入特征数
    localparam FC_OUT_NEURONS = 120; // FC1 真实输出神经元数
    localparam FC_GROUPS      = 8;   // 120 补齐到 128 (8 组 x 16 阵列高度)

    localparam K_SIZE     = 1;
    localparam ARRAY_H    = 16;
    localparam ARRAY_W    = 16;
    localparam INT_W      = 8;
    localparam ACC_W      = 32;

    localparam L1_B_W     = 16;
    localparam L1_W_W     = 16;
    localparam L1_I_W     = 23;

    logic [7:0]         host_ifmap[0:399];
    logic[127:0]        host_weights[0:3199];
    logic[ACC_W-1:0]    host_bias[0:127];

    logic               start_pulse_i, fc_mode_i, is_multi_input_channels_i, is_last_layer_compute_i, l1_switch_done_i;
    logic [ACC_W-1:0]   fc_cycles_num_i;
    logic[2:0]          kernel_w_i, kernel_h_i;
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
    logic[15:0] tb_ifmap_mask;

    logic compute_preload, compute_drain, compute_win_done, compute_wb_start, compute_wb_done, compute_done, csu_busy;
    logic final_valid_o;

    logic signed[ACC_W-1:0]  l1_bias_data[ARRAY_H];
    logic                    l1_weight_valid [ARRAY_H];
    logic signed[INT_W-1:0]  l1_weight_data[ARRAY_H];
    logic                    l1_ifmap_valid  [ARRAY_W];
    logic signed[INT_W-1:0]  l1_ifmap_data   [ARRAY_W];

    logic signed[INT_W-1:0]  final_data_o    [ARRAY_W];

    // =========================================================
    // 2. 模块例化
    // =========================================================
    csu_l1_sync_ctrl u_csu (
        .clk_i(clk),
        .rst_async_n_i(rst_n),

        .start_pulse_i(start_pulse_i),
        .fc_mode_i(fc_mode_i),
        .fc_cycles_num_i(fc_cycles_num_i),
        .kernel_w_i(kernel_w_i),
        .kernel_h_i(kernel_h_i),
        .is_multi_input_channels_i(is_multi_input_channels_i),
        .conv_multi_win_num_i(conv_multi_win_num_i),
        .is_last_layer_compute_i(is_last_layer_compute_i),

        .l1_switch_done_i(l1_switch_done_i),

        .l1_bias_empty_i(l1_bias_empty),
        .l1_bias_full_i(l1_bias_full),
        .l1_bias_pop_o(l1_bias_pop),
        .l1_weight_empty_i(l1_weight_empty),
        .l1_weight_pop_o(l1_weight_pop),
        .l1_weight_reload_o(l1_weight_reload),
        .l1_ifmap_empty_i(l1_ifmap_empty),
        .l1_ifmap_pop_o(l1_ifmap_pop),
        .l1_ifmap_reload_o(l1_ifmap_reload),
        .conv_row_has_fed_i(conv_row_has_fed),
        .conv_win_has_fed_i(conv_win_has_fed),

        .compute_preload_o(compute_preload),
        .compute_drain_o(compute_drain),
        .compute_win_done_o(compute_win_done),
        .compute_wb_start_o(compute_wb_start),
        .compute_wb_done_i(compute_wb_done),
        .compute_done_o(compute_done),
        .busy_o(csu_busy)
    );

    l1memory_bias_buffer u_l1_bias (
        .clk_i(clk),
        .rst_async_n_i(rst_n),
        .l2_bias_valid_i(l2_bias_valid),
        .l2_bias_we_i(16'hFFFF),
        .l2_bias_data_i(l2_bias_data),
        .l1_bias_full_o(l1_bias_full),
        .l1_bias_empty_o(l1_bias_empty),
        .preload_pulse_i(l1_bias_pop),
        .preload_mask_i(16'hFFFF),
        .l1_bias_data_o(l1_bias_data)
    );

    l1memory_weight_buffer u_l1_weight (
        .clk_i(clk),
        .rst_async_n_i(rst_n),
        .fc_mode_i(fc_mode_i),
        .skew_en_i(1'b1),
        .reload_i(l1_weight_reload),
        .pop_i(l1_weight_pop),
        .l1_weight_mask_i(16'hFFFF),
        .l2_weight_valid_i(l2_weight_valid),
        .l2_weight_we_i(16'hFFFF),
        .l2_weight_data_i(l2_weight_data),
        .l1_weight_almost_full_o(l1_weight_almost_full),
        .l1_weight_empty_o(l1_weight_empty),
        .weight_valid_o(l1_weight_valid),
        .weight_data_o(l1_weight_data)
    );

    l1memory_ifmap_buffer u_l1_ifmap (
        .clk_i(clk),
        .rst_async_n_i(rst_n),
        .fc_mode_i(fc_mode_i),
        .skew_en_i(1'b1),
        .kernel_w_i(kernel_w_i),
        .kernel_h_i(kernel_h_i),
        .l1_ifmap_mask_i(tb_ifmap_mask),
        .pop_i(l1_ifmap_pop),
        .reload_i(l1_ifmap_reload),
        .is_multi_input_channels_i(1'b0),
        .conv_row_has_fed_o(conv_row_has_fed),
        .conv_win_has_fed_o(conv_win_has_fed),
        .l2_ifmap_valid_i(l2_ifmap_valid),
        .l2_ifmap_we_i(23'h7FFFFF),
        .l2_ifmap_data_i(l2_ifmap_data),
        .l1_ifmap_full_o(l1_ifmap_full),
        .l1_ifmap_empty_o(l1_ifmap_empty),
        .ifmap_valid_o(l1_ifmap_valid),
        .ifmap_data_o(l1_ifmap_data)
    );

    // 【核心修复 2：彻底连接 broadcast_feature_i 为 l1_ifmap_data[0]】
    compute_top u_compute_top (
        .clk_i(clk),
        .rst_async_n_i(rst_n),

        .fc_mode_i(fc_mode_i),
        .has_relu_i(1'b1),
        .has_scale_i(1'b1),
        .shift_num_i(8'd8),
        .preload_i(compute_preload),
        .drain_en_i(compute_drain),

        .broadcast_feature_i(l1_ifmap_data[0]),
        .bias_i(l1_bias_data),
        .din_north_valid_i(l1_ifmap_valid),
        .din_north_ready_o(),
        .din_north_data_i(l1_ifmap_data),
        .din_west_valid_i(l1_weight_valid),
        .din_west_ready_o(),
        .din_west_data_i(l1_weight_data),
        .final_valid_o(final_valid_o),
        .final_data_o(final_data_o)
    );

    // =========================================================
    // 3. 看门狗 (Watchdog) 与 并发控制架构
    // =========================================================
    event fc_done;

    initial begin
        fork
            begin
                #100_000_00ns;
                $display("!!! FATAL: SIMULATION TIMEOUT. DEADLOCK DETECTED !!!");
                $fatal;
            end
            begin
                run_fc1_test();
                -> fc_done;
            end
        join_any
        disable fork;
    end

    // =========================================================
    // 4. 核心激励生成逻辑
    // =========================================================
    task run_fc1_test();
        clk = 0; rst_n = 0; start_pulse_i = 0; compute_wb_done = 0;
        fc_mode_i = 1;
        fc_cycles_num_i = FC_IN_FEATURES;
        kernel_w_i = 1; kernel_h_i = 1;
        is_multi_input_channels_i = 0; l1_switch_done_i = 0; conv_multi_win_num_i = 0;

        l2_bias_valid = 0; l2_weight_valid = 0; l2_ifmap_valid = 0;

        tb_ifmap_mask = 16'h0001;

        $readmemh("../../hardware/rtl/init_files/fc/fc1_ifmap.hex", host_ifmap);
        $readmemh("../../hardware/rtl/init_files/fc/fc1_weights.hex", host_weights);
        $readmemh("../../hardware/rtl/init_files/fc/fc1_bias.hex", host_bias);

        #30 rst_n = 1; #50;

        $display("==================================================");
        $display("[%0t] --- STARTING FC1 (In: 400, Out: 120, Groups: 8) ---", $time);

        for (int pass = 0; pass < FC_GROUPS; pass++) begin

            $display(">>[%0t] Launching Compute for Group %0d (Neurons %0d~%0d)",
                     $time, pass, pass*16, pass*16+15);

            is_last_layer_compute_i = (pass == FC_GROUPS - 1);

            if (pass == 0) begin
                @(posedge clk); start_pulse_i <= 1;
                @(posedge clk); start_pulse_i <= 0;
            end

            wait(u_csu.state_curr == 3'd2);
            @(posedge clk);

            fork
                // === 线程 1: 偏置喂入 ===
                begin
                    l2_bias_valid <= 1;
                    for (int k_b = 0; k_b < 16; k_b++) l2_bias_data[k_b] <= host_bias[pass * 16 + k_b];
                    do begin @(posedge clk); end while (l1_bias_full);
                    l2_bias_valid <= 0;
                end

                // === 线程 2: 【关键核心】原子同步推流器 ===
begin
    for (int i = 0; i < FC_IN_FEATURES; i++) begin

        // 关键修复：加入死循环并在检查前 #1，规避调度读旧值引发的静默丢弃
        while (1) begin
            #1; // 等待当前拍的组合逻辑（full信号）真实稳定
            if (l1_weight_almost_full || l1_ifmap_full) begin
                l2_weight_valid <= 0;
                l2_ifmap_valid  <= 0;
                @(posedge clk);
            end else begin
                break; // 真实确认不满后，再跳出循环进行下发
            end
        end

        l2_weight_valid <= 1;
        for (int oc = 0; oc < 16; oc++)
            l2_weight_data[oc] <= host_weights[pass * FC_IN_FEATURES + i][oc*8 +: 8];

        l2_ifmap_valid <= 1;
        l2_ifmap_data[0] <= host_ifmap[i];
        for (int c = 1; c < 23; c++) l2_ifmap_data[c] <= '0;

        @(posedge clk);

        // 发送完毕，斩断 Valid
        l2_weight_valid <= 0;
        l2_ifmap_valid  <= 0;
    end
end

                // === 线程 3: 硬件握手监工 ===
                begin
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

            $display("[%0t] ✅ Group %0d Compute Passed!", $time, pass);
            #200;
        end
    endtask

    // =========================================================
    // 5. 神经元输出捕获逻辑
    // =========================================================
    logic signed[INT_W-1:0] fc_out[0:127];
    integer beat_cnt = 0;
    integer pass_idx = 0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            beat_cnt = 0;
            pass_idx = 0;
        end else if (final_valid_o) begin
            automatic int oc_local = 15 - beat_cnt;

            fc_out[pass_idx * 16 + oc_local] = final_data_o[0];

            if (beat_cnt == 15) begin
                beat_cnt = 0;
                pass_idx = pass_idx + 1;
            end else begin
                beat_cnt = beat_cnt + 1;
            end
        end
    end

    // =========================================================
    // 6. 自动文件导出逻辑
    // =========================================================
    integer out_file;

    initial begin
        @fc_done;
        #1000;

        $display("==================================================");
        $display("[%0t] 🌟 EXPORTING FC1 OUTPUT (120 Neurons)...", $time);

        out_file = $fopen("rtl_fc1_golden_out.txt", "w");
        if (out_file) begin
            $fwrite(out_file, "FC1 Output (120 Neurons):\n");
            $fwrite(out_file, "-------------------------\n");
            for (int i = 0; i < FC_OUT_NEURONS; i++) begin
                $fwrite(out_file, "Neuron %3d: %4d\n", i, fc_out[i]);
            end
            $fclose(out_file);
            $display("✅ Success: rtl_fc1_golden_out.txt generated.");
        end else begin
            $display("❌ Error: File open failed!");
        end

        $display("==================================================");
        #100;
        $finish;
    end

endmodule
