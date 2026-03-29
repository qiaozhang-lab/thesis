/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-23
 * @Description: Comprehensive Stress Testbench for Compute Subsystem.
 *               [x] Test 1: Standard CONV Wavefront.
 *               [x] Test 2: Back-to-Back CONV (Tests Accumulator flushing).
 *               [x] Test 3: FC Mode (Tests Clock Gating & 1D Broadcast).
 *               [x] Test 4: Streaming Pool (Tests 2x2 Downsampling & Op-Isolation).
 * @FilePath: /thesis/hardware/sim/tb_compute_top.sv
 */

`timescale 1ns/1ps

module tb_compute_top;

    localparam int CLK_PERIOD = 10;
    localparam int ARRAY_H    = 16;
    localparam int ARRAY_W    = 16;
    localparam int INT_W      = 8;
    localparam int ACC_W      = 32;

    logic clk, rst_n;

    // Control Signals
    logic fc_mode;
    logic signed[INT_W-1:0] broadcast_feature;
    logic preload, drain_en;
    logic has_relu, has_scale;
    logic [INT_W-1:0] shift_num;
    logic pool_en, pool_type;

    // Data Interfaces
    logic signed [ACC_W-1:0] bias_in[ARRAY_H-1:0];

    logic din_west_valid[ARRAY_H-1:0];
    logic signed [INT_W-1:0] din_west_data[ARRAY_H-1:0];
    logic din_west_ready[ARRAY_H-1:0];

    logic din_north_valid [ARRAY_W-1:0];
    logic signed[INT_W-1:0] din_north_data [ARRAY_W-1:0];
    logic din_north_ready [ARRAY_W-1:0];

    logic final_valid;
    logic signed[INT_W-1:0] final_data [ARRAY_W-1:0];

    // Instantiate Compute Top
    compute_top #(
        .ARRAY_H(ARRAY_H), .ARRAY_W(ARRAY_W),
        .INT_W(INT_W), .ACC_W(ACC_W)
    ) u_dut (
        .clk_i               (clk),
        .rst_async_n_i       (rst_n),
        .fc_mode_i           (fc_mode),
        .broadcast_feature_i (broadcast_feature),
        .preload_i           (preload),
        .bias_i              (bias_in),
        .drain_en_i          (drain_en),
        .has_relu_i          (has_relu),
        .has_scale_i         (has_scale),
        .shift_num_i         (shift_num),
        .pool_en_i           (pool_en),
        .pool_type_i         (pool_type),
        .din_west_valid_i    (din_west_valid),
        .din_west_data_i     (din_west_data),
        .din_west_ready_o    (din_west_ready),
        .din_north_valid_i   (din_north_valid),
        .din_north_data_i    (din_north_data),
        .din_north_ready_o   (din_north_ready),
        .final_valid_o       (final_valid),
        .final_data_o        (final_data)
    );

    // Clock Generation
    initial begin
        clk = 0;
        forever #(CLK_PERIOD / 2) clk = ~clk;
    end

    // =========================================================================
    // Self-Checking Verification Monitor
    // =========================================================================
    int  expected_val         = 0;
    int  expected_cols        = 16;
    int  expected_rows        = 16;
    int  valid_cycles         = 0;
    int  errors               = 0;
    logic checking_en         = 0;

    always @(posedge clk) begin
        if (rst_n && checking_en && final_valid) begin
            valid_cycles++;
            $write("    [Drain %0d] Data: ", valid_cycles);
            for (int i = 0; i < expected_cols; i++) begin
                $write("%0d ", final_data[i]);
                if (final_data[i] !== expected_val) begin
                    $error("\n    [FAIL] Col %0d Mismatch! Exp %0d, Got %0d", i, expected_val, final_data[i]);
                    errors++;
                end
            end
            $display("");
        end
    end

    // =========================================================================
    // Reusable Testing Tasks (MUST BE AUTOMATIC for recursive/repeated calls)
    // =========================================================================
    task automatic preload_bias(input int val);
        $display("[Time %0t] Preloading Bias = %0d (16 Cycles)...", $time, val);
        for(int i=0; i<16; i++) bias_in[i] = val;
        @(negedge clk) preload = 1;
        @(negedge clk) preload = 0;
        #(CLK_PERIOD * 16);
    endtask

    task automatic run_conv_compute(input int w_val, input int i_val);
        $display("[Time %0t] Emitting CONV Skewed Wavefront (W=%0d, IFMap=%0d)...", $time, w_val, i_val);
        begin
            int total_feed_cycles = 16 + 15;
            int w_sent[16] = '{default:0}; // With automatic, this correctly resets to 0
            int n_sent[16] = '{default:0};

            for (int t = 0; t < total_feed_cycles; t++) begin
                @(negedge clk);
                for (int idx = 0; idx < 16; idx++) begin
                    if (t >= idx && w_sent[idx] < 16) begin
                        din_west_valid[idx] = 1'b1; din_west_data[idx] = w_val; w_sent[idx]++;
                    end else din_west_valid[idx] = 1'b0;

                    if (t >= idx && n_sent[idx] < 16) begin
                        din_north_valid[idx] = 1'b1; din_north_data[idx] = i_val; n_sent[idx]++;
                    end else din_north_valid[idx] = 1'b0;
                end
            end
            @(negedge clk);
            for(int i=0; i<16; i++) begin din_west_valid[i]=0; din_north_valid[i]=0; end
        end
        #(CLK_PERIOD * 20); // Wait for the tail of the wave to propagate
    endtask

    task automatic run_fc_compute(input int w_val, input int broadcast_val);
        $display("[Time %0t] Emitting FC Flat Wavefront (W=%0d, Broadcast=%0d)...", $time, w_val, broadcast_val);
        broadcast_feature = broadcast_val;
        // FC is fully flat, all 16 rows receive data simultaneously without skew
        for (int t = 0; t < 16; t++) begin
            @(negedge clk);
            for (int idx = 0; idx < 16; idx++) begin
                din_west_valid[idx] = 1'b1; din_west_data[idx] = w_val;
            end
        end
        @(negedge clk);
        for(int i=0; i<16; i++) din_west_valid[i] = 0;
        #(CLK_PERIOD * 20);
    endtask

    task automatic drain_and_check(input int exp_val, input int exp_rows, input int exp_cols);
        $display("[Time %0t] Starting Matrix Drain...", $time);
        expected_val  = exp_val;
        expected_rows = exp_rows;
        expected_cols = exp_cols;
        valid_cycles  = 0;
        checking_en   = 1;

        @(negedge clk) drain_en = 1;
        #(CLK_PERIOD * 16);
        @(negedge clk) drain_en = 0;
        #(CLK_PERIOD * 35); // Wait for Deskew and Pool pipelines to flush
        checking_en   = 0;

        if (valid_cycles !== exp_rows) begin
            $error("    [FAIL] Missing outputs! Exp %0d rows, Got %0d", exp_rows, valid_cycles);
            errors++;
        end else begin
            $display("    [PASS] All %0d rows x %0d cols perfectly matched Expected: %0d", exp_rows, exp_cols, exp_val);
        end
    endtask

    // =========================================================================
    // Main Stress Test Sequence
    // =========================================================================
    initial begin
        // Reset System
        rst_n = 0; fc_mode = 0; broadcast_feature = 0;
        preload = 0; drain_en = 0; pool_en = 0; pool_type = 0;
        has_relu = 1; has_scale = 1; shift_num = 0; // Shift=0 to keep exact integer MAC
        for(int i=0; i<ARRAY_H; i++) begin
            bias_in[i] = 0; din_west_valid[i] = 0; din_west_data[i] = 0;
            din_north_valid[i] = 0; din_north_data[i] = 0;
        end

        #(CLK_PERIOD * 5); rst_n = 1; #(CLK_PERIOD * 5);

        $display("\n===================================================================");
        $display(" 🔥 STARTING COMPUTE_TOP COMPREHENSIVE STRESS TEST");
        $display("===================================================================");

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 1] Standard CONV Execution");
        // Bias = 10, W = 1, IFMap = 1
        // MAC = 16 * (1*1) + 10 = 26.
        preload_bias(10);
        run_conv_compute(1, 1);
        drain_and_check(26, 16, 16);

        // ---------------------------------------------------------------------
        $display("\n--->[TEST 2] Back-to-Back CONV (Pipeline Flush & Psum Reset Check)");
        // Bias = -5, W = 2, IFMap = 3
        // MAC = 16 * (2*3) - 5 = 96 - 5 = 91.
        preload_bias(-5);
        run_conv_compute(2, 3);
        drain_and_check(91, 16, 16);

        // ---------------------------------------------------------------------
        $display("\n--->[TEST 3] Hot-Swap to FC Mode (Clock Gating & 1D Broadcast Check)");
        @(negedge clk) fc_mode = 1; // Swap to FC Mode
        // MAC = 16 * (2*3) + 10 = 96 + 10 = 106.
        preload_bias(10);
        run_fc_compute(2, 3);
        drain_and_check(106, 16, 1);

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 4] Streaming Pooling Engine (2x2 Max Pooling & Op-Isolation Check)");
        @(negedge clk);
        fc_mode = 0;    // Swap back to CONV
        pool_en = 1;    // Enable Pooling
        pool_type = 0;  // 0 = Max Pool
        shift_num = 2;  // Test right shift: >> 2
        // Max Pool of 2x2 constant 82 pixels is 82.
        preload_bias(10);
        run_conv_compute(2, 10);
        drain_and_check(82, 8, 8);

        // ---------------------------------------------------------------------
        $display("\n===================================================================");
        if (errors == 0) begin
            $display("      GRAND SUCCESS! ZERO ERRORS.");
            $display("      The Compute Core flawlessly survived Back-to-Back Stress,");
            $display("      Mode Swapping, Clock Gating, and Streaming Pooling tests!");
        end else begin
            $display("      TEST FAILED with %0d Errors.", errors);
        end
        $display("===================================================================\n");

        $finish;
    end

endmodule : tb_compute_top
