/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-23 22:59:23
 * @LastEditTime: 2026-03-23 23:08:00
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for l1memory_bias_buffer.
 *               Tests FWFT behavior, unified pointer synchronization,
 *               write masking, and output operand isolation.
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_l1memory_bias_buffer.sv
 */

`timescale 1ns/1ps

module tb_l1memory_bias_buffer;

    localparam int CLK_PERIOD      = 10;
    localparam int BANK_NUM_H      = 16;
    localparam int ACC_W           = 32;
    localparam int L1_BIAS_DEPTH   = 16;
    localparam int L1_BIAS_AW      = 4;

    logic                          clk;
    logic                          rst_n;

    // L2 Write Interface
    logic                          l2_bias_valid;
    logic[BANK_NUM_H-1:0]         l2_bias_we;
    logic signed[ACC_W-1:0]       l2_bias_data [BANK_NUM_H];
    logic                          l1_bias_full;
    logic                          l1_bias_empty;

    // Compute Interface
    logic                          preload_pulse;
    logic [BANK_NUM_H-1:0]         preload_mask;
    logic signed [ACC_W-1:0]       l1_bias_data[BANK_NUM_H];

    // DUT Instantiation
    l1memory_bias_buffer u_dut (
        .clk_i             (clk),
        .rst_async_n_i     (rst_n),
        .l2_bias_valid_i   (l2_bias_valid),
        .l2_bias_we_i      (l2_bias_we),
        .l2_bias_data_i    (l2_bias_data),
        .l1_bias_full_o    (l1_bias_full),
        .l1_bias_empty_o   (l1_bias_empty),
        .preload_pulse_i   (preload_pulse),
        .preload_mask_i    (preload_mask),
        .l1_bias_data_o    (l1_bias_data)
    );

    // Clock Generation
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    // Task to Push a Vector into L1
    task automatic push_vector(input logic [15:0] w_mask, input int seed_val);
        @(negedge clk);
        l2_bias_valid = 1'b1;
        l2_bias_we    = w_mask;
        for (int i = 0; i < BANK_NUM_H; i++) begin
            l2_bias_data[i] = seed_val + i;
        end
        @(negedge clk);
        l2_bias_valid = 1'b0;
        l2_bias_we    = '0;
        // Wait one cycle to ensure wr_ptr is updated at posedge and empty_o is de-asserted
        @(negedge clk);
    endtask

    // Task to Pop a Vector and check output
    task automatic pop_and_check(input logic [15:0] w_mask, input logic [15:0] r_mask, input int expected_seed);
        logic signed [ACC_W-1:0] expected_val;

        // 1. Set the read mask (Combinatorial path)
        preload_mask = r_mask;

        // 2. Wait a tiny bit for the RTL always_comb to reflect changes
        #1;

        $display("[Checking] Time %0t | W_Mask: %b | R_Mask: %b | Seed: %0d", $time, w_mask, r_mask, expected_seed);

        if (l1_bias_empty) begin
            $error("[Fatal] FIFO is EMPTY, cannot check data!");
        end

        // 3. Perform the check
        for (int i = 0; i < BANK_NUM_H; i++) begin
            // 核心修复：只有写的时候允许了(w_mask)，并且读的时候也允许了(r_mask)，才会有有效值！
            expected_val = (w_mask[i] & r_mask[i]) ? (expected_seed + i) : 32'd0;
            if (l1_bias_data[i] !== expected_val) begin
                $error("    [Mismatch] Ch %0d | Exp: %0d, Got: %0d", i, expected_val, l1_bias_data[i]);
            end
        end

        // 4. Pulse the pop signal to move rd_ptr
        @(negedge clk);
        preload_pulse = 1'b1;
        @(negedge clk);
        preload_pulse = 1'b0;
        preload_mask  = '0; // Reset mask for safety
    endtask

    // Main Test Sequence
    initial begin
        rst_n = 0;
        l2_bias_valid = 0;
        l2_bias_we = '0;
        preload_pulse = 0;
        preload_mask = '0;
        for (int i = 0; i < BANK_NUM_H; i++) l2_bias_data[i] = '0;

        #(CLK_PERIOD * 10);
        rst_n = 1;
        #(CLK_PERIOD * 5);

        $display("\n--- Test 1: Full Vector Push/Pop ---");
        push_vector(16'hFFFF, 100);
        pop_and_check(16'hFFFF, 16'hFFFF, 100);

        $display("\n--- Test 2: Masked Channel Write (Partial Write) ---");
        // Only write Low 8 channels. High 8 channels should be 0 in memory.
        push_vector(16'h00FF, 500);
        // Read with all 1s mask. Ch 8-15 should correctly return 0.
        pop_and_check(16'h00FF, 16'hFFFF, 500);

        $display("\n--- Test 3: Read Operand Isolation (Partial Read) ---");
        // Write all 16 channels
        push_vector(16'hFFFF, 900);
        // Mask out even channels (Read 1010_1010...)
        pop_and_check(16'hFFFF, 16'hAAAA, 900);

        $display("\n--- Test 4: Back-to-Back Fill and Drain ---");
        for (int i = 0; i < L1_BIAS_DEPTH; i++) begin
            push_vector(16'hFFFF, (i+1)*10);
        end

        $display("FIFO Full Status: %b", l1_bias_full);

        for (int i = 0; i < L1_BIAS_DEPTH; i++) begin
            pop_and_check(16'hFFFF, 16'hFFFF, (i+1)*10);
        end
        $display("FIFO Empty Status: %b", l1_bias_empty);

        $display("\n--- Verification Complete ---");
        $finish;
    end

endmodule : tb_l1memory_bias_buffer
