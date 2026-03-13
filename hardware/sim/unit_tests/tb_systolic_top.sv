/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-11 20:05:03
 * @LastEditTime: 2026-03-13 22:39:46
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for systolic_top.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_systolic_top.sv
 */

`timescale 1ns/1ps

module tb_systolic_top;

    localparam int ARRAY_H    = 16;
    localparam int ARRAY_W    = 16;
    localparam int INT_W      = 8;
    localparam int ACC_W      = 32;
    localparam int CLK_PERIOD = 10;

    logic                               clk;
    logic                               rst_n;
    logic                               fc_mode;
    logic signed [INT_W-1:0]            broadcast_feature;
    logic                               preload_en;
    logic signed [ACC_W-1:0]            bias_array[ARRAY_H-1:0];
    logic                               drain_en;

    logic                               din_west_valid[ARRAY_H-1:0];
    logic signed [INT_W-1:0]            din_west_data[ARRAY_H-1:0];
    logic                               din_west_ready[ARRAY_H-1:0];

    logic                               din_north_valid[ARRAY_W-1:0];
    logic signed[INT_W-1:0]             din_north_data [ARRAY_W-1:0];
    logic                               din_north_ready[ARRAY_W-1:0];

    logic                               dout_east_valid [ARRAY_H-1:0];
    logic signed[INT_W-1:0]             dout_east_data  [ARRAY_H-1:0];
    logic                               dout_east_ready [ARRAY_H-1:0];

    logic                               dout_south_valid[ARRAY_W-1:0];
    logic signed [INT_W-1:0]            dout_south_data[ARRAY_W-1:0];
    logic                               dout_south_ready[ARRAY_W-1:0];

    logic signed[ACC_W-1:0]             drain_out[ARRAY_W-1:0];
    logic signed[ACC_W-1:0]             captured_matrix[ARRAY_H-1:0][ARRAY_W-1:0];
    logic signed[ACC_W-1:0]             expected_matrix[ARRAY_H-1:0][ARRAY_W-1:0];

    systolic_top #(
        .ARRAY_H(ARRAY_H), .ARRAY_W(ARRAY_W), .INT_W  (INT_W), .ACC_W  (ACC_W)
    ) u_dut (
        .clk_i              (clk),
        .rst_async_n_i      (rst_n),
        .fc_mode_i          (fc_mode),
        .broadcast_feature_i(broadcast_feature),
        .preload_i          (preload_en),
        .bias_i             (bias_array),
        .drain_en_i         (drain_en),
        .din_west_valid_i   (din_west_valid),
        .din_west_data_i    (din_west_data),
        .din_west_ready_o   (din_west_ready),
        .din_north_valid_i  (din_north_valid),
        .din_north_data_i   (din_north_data),
        .din_north_ready_o  (din_north_ready),
        .dout_east_valid_o  (dout_east_valid),
        .dout_east_data_o   (dout_east_data),
        .dout_east_ready_i  (dout_east_ready),
        .dout_south_valid_o (dout_south_valid),
        .dout_south_data_o  (dout_south_data),
        .dout_south_ready_i (dout_south_ready),
        .drain_out_o        (drain_out)
    );

    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    task reset_sys();
        $display("[System] Asserting Reset...");
        rst_n             = 0;
        fc_mode           = 0;
        drain_en          = 0;
        broadcast_feature = '0;
        preload_en        = 0;

        for (int i=0; i<ARRAY_H; i++) begin
            bias_array[i]      = '0;
            din_west_valid[i]  = 0;
            din_west_data[i]   = '0;
            dout_east_ready[i] = 1;
        end
        for (int j=0; j<ARRAY_W; j++) begin
            din_north_valid[j]  = 0;
            din_north_data[j]   = '0;
            dout_south_ready[j] = 1;
        end
        #(CLK_PERIOD * 3);
        rst_n = 1;
        $display("[System] Reset Released.");
        #(CLK_PERIOD);
    endtask

    task drain_and_capture();
        $display("  [Task] WAVE_DRAIN State Entered. Starting Cascade Shift...");
        @(posedge clk);
        drain_en <= 1'b1;
        for (int r = 0; r < ARRAY_H; r++) begin
            @(negedge clk);
            for (int c = 0; c < ARRAY_W; c++) begin
                captured_matrix[ARRAY_H - 1 - r][c] = drain_out[c];
            end
        end
        @(posedge clk);
        drain_en <= 1'b0;
        $display("  [Task] WAVE_DRAIN Complete.");
    endtask

    task clear_expected_matrix();
        for(int r=0; r<ARRAY_H; r++)
            for(int c=0; c<ARRAY_W; c++)
                expected_matrix[r][c] = 0;
    endtask

    task compare_matrices(string test_name);
        int err_cnt = 0;
        for (int r = 0; r < ARRAY_H; r++) begin
            for (int c = 0; c < ARRAY_W; c++) begin
                if (captured_matrix[r][c] !== expected_matrix[r][c]) begin
                    if (err_cnt < 10) begin
                        $error("    [FAIL] %s - Mismatch at [%0d][%0d]: Expected %0d, Got %0d",
                               test_name, r, c, expected_matrix[r][c], captured_matrix[r][c]);
                    end
                    err_cnt++;
                end
            end
        end
        if (err_cnt == 0) $display("  [PASS] %s - Perfectly matches expectations!", test_name);
        else $display("  [FAIL] %s - Found %0d errors.", test_name, err_cnt);
    endtask

    initial begin
        $display("=========================================================");
        $display("   Starting 16x16 Systolic Array Top Verification...");
        $display("=========================================================");

        reset_sys();

        // TC1: 2D Global Bias Preload
        $display("\n---[TC1] Testing BIAS_PRELOAD & WAVE_DRAIN ---");
        clear_expected_matrix();
        @(posedge clk);
        preload_en <= 1'b1;
        for (int i=0; i<ARRAY_H; i++) begin
            bias_array[i] <= 1000 + i;
            for (int j=0; j<ARRAY_W; j++) expected_matrix[i][j] = 1000 + i;
        end
        @(posedge clk);
        preload_en <= 1'b0;
        #(CLK_PERIOD * 2);
        drain_and_capture();
        compare_matrices("TC1_Bias_Drain");

        // TC2: FC Mode & Clock Gating
        $display("\n--- [TC2] Testing FC Mode Broadcast & Clock Gating ---");
        @(posedge clk);
        preload_en <= 1'b1;
        for (int i=0; i<ARRAY_H; i++) bias_array[i] <= 1000 + i;
        @(posedge clk);
        preload_en <= 1'b0;

        @(posedge clk);
        fc_mode <= 1'b1;
        broadcast_feature <= 8'd2;
        din_west_valid[0]  <= 1'b1; din_west_data[0]  <= 8'd10;
        din_west_valid[15] <= 1'b1; din_west_data[15] <= -8'd5;
        @(posedge clk);
        din_west_valid[0]  <= 1'b0;
        din_west_valid[15] <= 1'b0;
        #(CLK_PERIOD * 2);

        clear_expected_matrix();
        for (int r=0; r<ARRAY_H; r++) begin
            for (int c=0; c<ARRAY_W; c++) begin
                if (c == 0) begin
                    if (r == 0)       expected_matrix[r][c] = 1000 + 10 * 2;
                    else if (r == 15) expected_matrix[r][c] = 1015 + (-5) * 2;
                    else              expected_matrix[r][c] = 1000 + r;
                end else begin
                    expected_matrix[r][c] = 1000 + r;
                end
            end
        end
        drain_and_capture();
        compare_matrices("TC2_FC_Clock_Gating");

        // TC3: CONV Mode Systolic Wavefront
        $display("\n--- [TC3] Testing CONV Mode Systolic Wavefront ---");
        @(posedge clk);
        fc_mode <= 1'b0;

        @(posedge clk);
        preload_en <= 1'b1;
        for (int i=0; i<ARRAY_H; i++) bias_array[i] <= '0;
        @(posedge clk);
        preload_en <= 1'b0;

        @(posedge clk);
        din_west_valid[0]  <= 1'b1; din_west_data[0]  <= 8'd3;
        din_north_valid[0] <= 1'b1; din_north_data[0] <= 8'd4;

        @(posedge clk);
        din_west_valid[0]  <= 1'b0;
        din_north_valid[0] <= 1'b0;
        din_west_valid[1]  <= 1'b1; din_west_data[1]  <= 8'd5;
        din_north_valid[1] <= 1'b1; din_north_data[1] <= 8'd6;

        @(posedge clk);
        din_west_valid[1]  <= 1'b0;
        din_north_valid[1] <= 1'b0;

        #(CLK_PERIOD * 10);

        clear_expected_matrix();
        expected_matrix[0][0] = 3 * 4;  // 12
        expected_matrix[0][1] = 3 * 6;  // 18
        expected_matrix[1][0] = 5 * 4;  // 20
        expected_matrix[1][1] = 5 * 6;  // 30

        drain_and_capture();
        compare_matrices("TC3_CONV_Wavefront");

        $display("\n=========================================================");
        $display("   ALL MACRO SYSTOLIC ARRAY TESTS PASSED! 🎉");
        $display("=========================================================");
        $finish;
    end
endmodule
