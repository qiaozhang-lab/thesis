/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-11 18:50:05
 * @LastEditTime: 2026-03-11 18:51:57
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for fc_pe.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_fc_pe.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

// ====================================================================
// Testbench Top
// ====================================================================
module tb_fc_pe;

    // Parameters
    localparam int INT_W = 8;
    localparam int ACC_W = 32;
    localparam int CLK_PERIOD = 10;

    // DUT Signals
    logic                       clk             ;
    logic                       rst_n           ;
    logic                       fc_mode         ;
    logic signed [INT_W-1:0]    broadcast_feat  ;
    logic                       preload_en      ;
    logic signed [ACC_W-1:0]    preload_num     ;
    logic signed [ACC_W-1:0]    result_out      ;

    // Interfaces
    stream_if in_west  ();
    stream_if in_north ();
    stream_if out_east ();
    stream_if out_south();

    // ====================================================================
    // DUT Instantiation
    // ====================================================================
    fc_pe #(
        .INT_W(INT_W),
        .ACC_W(ACC_W)
    ) u_dut (
        .clk_i              (clk),
        .rst_async_n_i      (rst_n),
        .fc_mode_i          (fc_mode),
        .broadcast_feature  (broadcast_feat),
        .preload_i          (preload_en),
        .preload_num_i      (preload_num),
        .din_west           (in_west.slave),
        .dout_east          (out_east.master),
        .din_north          (in_north.slave),
        .dout_south         (out_south.master),
        .result_o           (result_out)
    );

    // ====================================================================
    // Clock Generation
    // ====================================================================
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    // ====================================================================
    // Verification Tasks (Driver & Monitor)
    // ====================================================================
    task reset_sys();
        $display("[System] Asserting Reset...");
        rst_n           = 0;
        fc_mode         = 0;
        broadcast_feat  = '0;
        preload_en      = 0;
        preload_num     = '0;

        in_west.valid   = 0;
        in_west.data    = '0;
        in_north.valid  = 0;
        in_north.data   = '0;

        out_east.ready  = 1; // Default ready to receive
        out_south.ready = 1;

        #(CLK_PERIOD * 2.5);
        rst_n = 1;
        $display("[System] Reset Released.");
        #(CLK_PERIOD);
    endtask

    task do_preload(input logic signed [ACC_W-1:0] bias_val);
        @(posedge clk);
        preload_en  <= 1'b1;
        preload_num <= bias_val;
        @(posedge clk);
        preload_en  <= 1'b0;
        $display("[Task] Preloaded Bias: %0d", bias_val);
    endtask

    // ====================================================================
    // Main Test Stimulus
    // ====================================================================
    initial begin
        $display("=================================================");
        $display("   Starting FC_PE Unit Testing...");
        $display("=================================================");

        // Initialize
        reset_sys();

        // -----------------------------------------------------------
        // TEST CASE 1: Bias Preload
        // -----------------------------------------------------------
        $display("\n---[TC1] Testing Bias Preload ---");
        do_preload(32'd100);
        #(CLK_PERIOD);
        if (result_out === 32'd100) $display("  [PASS] TC1: Bias successfully preloaded.");
        else $error("  [FAIL] TC1: Bias preload failed! Expected 100, got %0d", result_out);


        // -----------------------------------------------------------
        // TEST CASE 2: CONV Mode (Systolic MAC & Propagation)
        // -----------------------------------------------------------
        $display("\n--- [TC2] Testing CONV Mode (Output-Stationary MAC) ---");
        fc_mode = 0; // Enter CONV mode

        // Feed Weight=5 (West), IFMap=3 (North)
        @(posedge clk);
        in_west.valid  <= 1'b1;
        in_west.data   <= 8'd5;
        in_north.valid <= 1'b1;
        in_north.data  <= 8'd3;

        @(posedge clk);
        // Withdraw inputs
        in_west.valid  <= 1'b0;
        in_north.valid <= 1'b0;

        #(CLK_PERIOD * 0.1); // Small delay to check combinational output

        // Accumulator Check: 100(Bias) + 5*3 = 115
        if (result_out === 32'd115) $display("  [PASS] TC2_A: MAC computed correctly (100 + 5*3 = 115).");
        else $error("  [FAIL] TC2_A: MAC Error! Expected 115, got %0d", result_out);

        // Propagation Check: data should be passed to east/south in the next cycle
        if (out_east.valid && out_east.data === 8'd5) $display("  [PASS] TC2_B: Weight correctly passed to East.");
        else $error("  [FAIL] TC2_B: East propagation failed!");

        if (out_south.valid && out_south.data === 8'd3) $display("  [PASS] TC2_C: IFMap correctly passed to South.");
        else $error("  [FAIL] TC2_C: South propagation failed!");


        // -----------------------------------------------------------
        // TEST CASE 3: FC Mode (Broadcast & Downstream Clock Gating)
        // -----------------------------------------------------------
        $display("\n---[TC3] Testing FC Mode (Broadcast & Ready Masking) ---");

        // 1. Clear accumulator first
        do_preload(32'd0);

        // 2. Set FC Mode
        @(posedge clk);
        fc_mode = 1; // Enter FC mode

        // 3. Simulate downstream PE being Clock Gated (ready = 0)
        // In original bug, this would deadlock the PE. With our fix, it should proceed.
        out_east.ready  = 1'b0;
        out_south.ready = 1'b0;

        // 4. Feed Broadcast Feature = -2, Weight (West) = 10
        // Notice we DO NOT provide din_north.valid, simulating broadcast mode
        in_west.valid   <= 1'b1;
        in_west.data    <= 8'd10;
        broadcast_feat  <= -8'd2;
        in_north.valid  <= 1'b0; // Explicitly 0!

        @(posedge clk);
        in_west.valid   <= 1'b0;

        #(CLK_PERIOD * 0.1);

        // Accumulator Check: 0 + 10 * (-2) = -20
        // Using signed logic!
        if (result_out === -32'd20) $display("  [PASS] TC3_A: FC Mode MAC computed correctly (10 * -2 = -20).");
        else $error("  [FAIL] TC3_A: FC MAC Error! Expected -20, got %0d", $signed(result_out));

        // Output Check: In FC mode, output data should be forced to 0
        if (out_east.data === 8'd0 && out_south.data === 8'd0)
            $display("  [PASS] TC3_B: FC Mode output zero-forcing works correctly.");
        else
            $error("  [FAIL] TC3_B: FC Mode outputs should be 0!");

        $display("\n=================================================");
        $display("   ALL TESTS COMPLETED.");
        $display("=================================================");
        $finish;
    end

endmodule
