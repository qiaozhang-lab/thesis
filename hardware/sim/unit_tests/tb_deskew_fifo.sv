/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-13 21:15:52
 * @LastEditTime: 2026-04-05 18:58:21
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for deskew_fifo.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_deskew_fifo.sv
 */

`timescale 1ns/1ps

module tb_deskew_fifo;

    // ====================================================================
    // 1. Parameters & Signals
    // ====================================================================
    localparam int ARRAY_W    = 16;
    localparam int DATA_W     = 32;
    localparam int CLK_PERIOD = 10;
    localparam int NUM_WAVES  = 4;

    logic                        clk;
    logic                        rst_n;

    // DUT Inputs
    logic                        din_valid [ARRAY_W-1:0];
    logic signed [DATA_W-1:0]    din_data  [ARRAY_W-1:0];

    // DUT Outputs
    logic                        dout_valid;
    logic signed [DATA_W-1:0]    dout_data[ARRAY_W-1:0];

    // Verification control
    logic                        start_wave;
    int                          waves_received;

    // ====================================================================
    // 2. DUT Instantiation
    // ====================================================================
    deskew_fifo #(
        .ARRAY_W(ARRAY_W),
        .DATA_W (DATA_W)
    ) u_dut (
        .clk_i         (clk),
        .rst_async_n_i (rst_n),
        .din_valid_i   (din_valid),
        .din_data_i    (din_data),
        .dout_valid_o  (dout_valid),
        .dout_data_o   (dout_data)
    );

    // ====================================================================
    // 3. Clock Generation
    // ====================================================================
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    // ====================================================================
    // 4. Stimulus Task (Simulate Skewed Wavefront from Systolic Array)
    // ====================================================================
    initial begin
        start_wave = 0;
        for (int j = 0; j < ARRAY_W; j++) begin
            automatic int col = j;
            fork
                begin
                    @(posedge start_wave);


                    repeat(col) @(posedge clk);

                    for (int w = 0; w < NUM_WAVES; w++) begin
                        din_valid[col] <= 1'b1;
                        din_data[col]  <= (w + 1) * 100 + col;
                        @(posedge clk);
                    end

                    din_valid[col] <= 1'b0;
                    din_data[col]  <= '0;
                end
            join_none
        end
    end

    // ====================================================================
    // 5. Output Monitor & Checker (Verify the "Flattened" Vector)
    // ====================================================================
    initial begin
        waves_received = 0;
        forever begin
            @(posedge clk);
            if (dout_valid) begin
                waves_received++;
                $display("---------------------------------------------------------");
                $display("[Time %0t] 🌊 Wavefront %0d successfully ALIGNED & FLATTENED!", $time, waves_received);
                $display("---------------------------------------------------------");

                $write("Aligned Vector:[");
                for (int j = 0; j < ARRAY_W; j++) begin
                    $write("%0d", dout_data[j]);
                    if (j < ARRAY_W-1) $write(", ");
                end
                $write("]\n");

                for (int j = 0; j < ARRAY_W; j++) begin
                    automatic int expected_val = waves_received * 100 + j;
                    if (dout_data[j] !== expected_val) begin
                        $error("  [FAIL] Column %0d mismatch! Expected %0d, Got %0d", j, expected_val, dout_data[j]);
                        $finish;
                    end
                end
                $display("  [PASS] Checker: All 16 columns matched perfectly in the SAME cycle!");

                if (waves_received == NUM_WAVES) begin
                    $display("\n=========================================================");
                    $display("   DE-SKEW FIFO VERIFICATION COMPLETED. 🎉");
                    $display("=========================================================");
                    $finish;
                end
            end
        end
    end

    // ====================================================================
    // 6. Main Flow
    // ====================================================================
    initial begin
        $display("=========================================================");
        $display("   Starting De-skew FIFOs (Wavefront Aligner) Test...");
        $display("=========================================================");

        // Init signals
        rst_n = 0;
        for (int j = 0; j < ARRAY_W; j++) begin
            din_valid[j] = 0;
            din_data[j]  = 0;
        end

        #(CLK_PERIOD * 3);
        rst_n = 1;
        $display("[System] Reset Released. Injecting Skewed Wavefronts...\n");
        #(CLK_PERIOD);

        start_wave = 1;
    end

endmodule
