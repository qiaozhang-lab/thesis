/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-14 11:45:59
 * @LastEditTime: 2026-03-14 11:47:00
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for streaming_pool.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_stream_pooling.sv
 */
`timescale 1ns/1ps

module tb_streaming_pool;

    // ====================================================================
    // 1. Parameters & Signals
    // ====================================================================
    localparam int ARRAY_W    = 16;
    localparam int DATA_W     = 8;
    localparam int CLK_PERIOD = 10;

    logic                        clk;
    logic                        rst_n;

    // CSR Configs
    logic                        pool_en;
    logic                        pool_type; // 0: Max, 1: Avg

    // DUT Inputs
    logic                        valid_in;
    logic signed [DATA_W-1:0]    data_in[ARRAY_W-1:0];

    // DUT Outputs
    logic                        valid_out;
    logic signed [DATA_W-1:0]    data_out[ARRAY_W-1:0];

    // ====================================================================
    // 2. DUT Instantiation
    // ====================================================================
    streaming_pool #(
        .ARRAY_W(ARRAY_W),
        .DATA_W (DATA_W)
    ) u_dut (
        .clk_i         (clk),
        .rst_async_n_i (rst_n),
        .pool_en_i     (pool_en),
        .pool_type_i   (pool_type),
        .valid_i       (valid_in),
        .data_i        (data_in),
        .valid_o       (valid_out),
        .data_o        (data_out)
    );

    // ====================================================================
    // 3. Clock Generation
    // ====================================================================
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    // ====================================================================
    // 4. Verification Tasks
    // ====================================================================
    task reset_sys();
        $display("[System] Asserting Reset...");
        rst_n       = 0;
        pool_en     = 0;
        pool_type   = 0;
        valid_in    = 0;
        for (int i=0; i<ARRAY_W; i++) data_in[i] = '0;

        #(CLK_PERIOD * 3);
        rst_n = 1;
        $display("[System] Reset Released.");
        #(CLK_PERIOD);
    endtask

    // 清空输入
    task clear_input();
        valid_in <= 1'b0;
        for (int i=0; i<ARRAY_W; i++) data_in[i] <= '0;
    endtask

    // ====================================================================
    // 5. Main Test Flow
    // ====================================================================
    initial begin
        $display("=========================================================");
        $display("   Starting Streaming Pooling Engine (SPE) Test...");
        $display("=========================================================");

        reset_sys();

        // -----------------------------------------------------------
        // [TC1] Bypass Mode Test (Operand Isolation & Passthrough)
        // -----------------------------------------------------------
        $display("\n--- [TC1] Testing Bypass Mode ---");
        @(posedge clk);
        pool_en   <= 1'b0; // Bypass
        valid_in  <= 1'b1;
        for (int i=0; i<ARRAY_W; i++) data_in[i] <= 10 + i; // 10, 11, 12...

        #(CLK_PERIOD * 0.1); // 等待组合逻辑传播

        if (valid_out === 1'b1 && data_out[0] === 8'd10 && data_out[15] === 8'd25) begin
            $display("  [PASS] TC1: Data perfectly passed through in Bypass Mode.");
        end else begin
            $error("  [FAIL] TC1: Bypass Mode failed.");
        end
        @(posedge clk) clear_input();
        #(CLK_PERIOD);


        // -----------------------------------------------------------
        // [TC2] 2x2 MAX Pooling Test
        // -----------------------------------------------------------
        $display("\n--- [TC2] Testing 2x2 MAX Pooling ---");
        @(posedge clk);
        pool_en   <= 1'b1; // Enable Pool
        pool_type <= 1'b0; // Max Pool

        // 馈入偶数行 (Row 0)
        valid_in  <= 1'b1;
        // Window 0: 10, 15 | Window 1: -5, -10 | Window 2: 120, 127
        data_in[0] <= 8'd10;  data_in[1] <= 8'd15;
        data_in[2] <= -8'd5;  data_in[3] <= -8'd10;
        data_in[4] <= 8'd120; data_in[5] <= 8'd127;

        #(CLK_PERIOD * 0.1);
        if (valid_out === 1'b0) $display("  [PASS] TC2_A: Even Row correctly buffered, NO valid output (Zero-cycle penalty).");
        else $error("  [FAIL] TC2_A: Output should NOT be valid on Even Row!");

        // 馈入奇数行 (Row 1)
        @(posedge clk);
        valid_in  <= 1'b1;
        // Window 0: 12, 18 | Window 1: -2, -8 | Window 2: 0, 0
        data_in[0] <= 8'd12;  data_in[1] <= 8'd18;
        data_in[2] <= -8'd2;  data_in[3] <= -8'd8;
        data_in[4] <= 8'd0;   data_in[5] <= 8'd0;

        #(CLK_PERIOD * 0.1);
        if (valid_out === 1'b1) begin
            $display("  [PASS] TC2_B: Odd Row arrived, Valid triggered successfully.");
            // 验证 Max 逻辑
            // Win 0 Max(10,15,12,18) = 18
            // Win 1 Max(-5,-10,-2,-8) = -2 (验证负数比较)
            // Win 2 Max(120,127,0,0) = 127
            if (data_out[0] === 8'd18 && data_out[1] === -8'd2 && data_out[2] === 8'd127)
                $display("  [PASS] TC2_C: Max Pooling computed correctly (including negative numbers).");
            else
                $error("[FAIL] TC2_C: Max Pool mismatch! Got: %0d, %0d, %0d", data_out[0], data_out[1], data_out[2]);

            // 验证高位补零 (Zero-padding)
            if (data_out[15] === 8'd0)
                $display("[PASS] TC2_D: Upper bus half perfectly zero-padded.");
            else
                $error("  [FAIL] TC2_D: Upper bus should be 0!");
        end else begin
            $error("[FAIL] TC2_B: Valid should be HIGH on Odd Row!");
        end
        @(posedge clk) clear_input();
        #(CLK_PERIOD);


        // -----------------------------------------------------------
        // [TC3] 2x2 AVG Pooling Test
        // -----------------------------------------------------------
        $display("\n---[TC3] Testing 2x2 AVG Pooling ---");
        @(posedge clk);
        pool_en   <= 1'b1;
        pool_type <= 1'b1; // Avg Pool

        // 馈入偶数行 (Row 0)
        valid_in  <= 1'b1;
        // Window 0: 10, 20 | Window 1: -10, -20 | Window 2: 5, -5
        data_in[0] <= 8'd10;   data_in[1] <= 8'd20;
        data_in[2] <= -8'd10;  data_in[3] <= -8'd20;
        data_in[4] <= 8'd5;    data_in[5] <= -8'd5;

        // 馈入奇数行 (Row 1)
        @(posedge clk);
        valid_in  <= 1'b1;
        // Window 0: 30, 40 | Window 1: -30, -40 | Window 2: 5, -5
        data_in[0] <= 8'd30;   data_in[1] <= 8'd40;
        data_in[2] <= -8'd30;  data_in[3] <= -8'd40;
        data_in[4] <= 8'd5;    data_in[5] <= -8'd5;

        #(CLK_PERIOD * 0.1);
        if (valid_out === 1'b1) begin
            // 验证 Avg 逻辑
            // Win 0 Avg(10+20+30+40)/4 = 100/4 = 25
            // Win 1 Avg(-10-20-30-40)/4 = -100/4 = -25
            // Win 2 Avg(5-5+5-5)/4 = 0/4 = 0
            if (data_out[0] === 8'd25 && data_out[1] === -8'd25 && data_out[2] === 8'd0)
                $display("  [PASS] TC3_A: Average Pooling computed correctly (sum and shift verified).");
            else
                $error("  [FAIL] TC3_A: Avg Pool mismatch! Got: %0d, %0d, %0d", data_out[0], data_out[1], data_out[2]);
        end else begin
            $error("  [FAIL] TC3_A: Valid should be HIGH on Odd Row!");
        end
        @(posedge clk) clear_input();

        $display("\n=========================================================");
        $display("   STREAMING POOLING VERIFICATION COMPLETED. 🎉");
        $display("=========================================================");
        $finish;
    end

endmodule
