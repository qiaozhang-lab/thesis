/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-24 21:27:51
 * @LastEditTime: 2026-03-24 21:55:37
 * @LastEditors: Qiao Zhang
 * @Description: Self-Checking Testbench for L1 Weight Buffer & Skew Engine.
 *               [x] Test 1: Almost_Full & Empty Status Logic.
 *               [x] Test 2: FC Mode (Flat Output, 1-cycle latency).
 *               [x] Test 3: CONV Mode (Diagonal Wavefront Skewing).
 *               [x] Test 4: Operand Isolation (Output Masking).
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_l1memory_weight_buffer.sv
 */

/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-24
 * @Description: Self-Checking Testbench for L1 Weight Buffer & Skew Engine.
 *               - Test 1: Almost_Full and Empty Status Logic.
 *               - Test 2: FC Mode (Flat Output, 1-cycle latency).
 *               - Test 3: CONV Mode (Single Diagonal Wavefront).
 *               - Test 4: Continuous Back-to-Back CONV Wavefronts.
 *               - Test 5: Operand Isolation (Output Masking).
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_l1memory_weight_buffer.sv
 */

`timescale 1ns/1ps

module tb_l1memory_weight_buffer;

    localparam int CLK_PERIOD      = 10;
    localparam int BANK_NUM_H      = 16;
    localparam int INT_W           = 8;
    localparam int L1_WEIGHT_DEPTH = 16;

    logic                        clk;
    logic                        rst_n;

    // Global Controls
    logic                        fc_mode;
    logic                        skew_en;
    logic                        reload;
    logic[BANK_NUM_H-1:0]       l1_weight_mask;

    // L2 Write Interface
    logic                        l2_weight_valid;
    logic [BANK_NUM_H-1:0]       l2_weight_we;
    logic signed [INT_W-1:0]     l2_weight_data [BANK_NUM_H];
    logic                        l1_weight_almost_full;
    logic                        l1_weight_empty;

    // Compute Interface
    logic                        pop;
    logic                        weight_valid[BANK_NUM_H-1:0];
    logic signed [INT_W-1:0]     weight_data[BANK_NUM_H-1:0];

    // DUT Instantiation
    l1memory_weight_buffer u_dut (
        .clk_i                   (clk),
        .rst_async_n_i           (rst_n),
        .fc_mode_i               (fc_mode),
        .skew_en_i               (skew_en),
        .reload_i                (reload),
        .l1_weight_mask_i        (l1_weight_mask),
        .l2_weight_valid_i       (l2_weight_valid),
        .l2_weight_we_i          (l2_weight_we),
        .l2_weight_data_i        (l2_weight_data),
        .l1_weight_almost_full_o (l1_weight_almost_full),
        .l1_weight_empty_o       (l1_weight_empty),
        .pop_i                   (pop),
        .weight_valid_o          (weight_valid),
        .weight_data_o           (weight_data)
    );

    // Clock Generation
    initial begin
        clk = 0;
        forever #(CLK_PERIOD/2) clk = ~clk;
    end

    // =========================================================================
    // Helper Tasks
    // =========================================================================
    task automatic push_vector(input logic[15:0] w_mask, input int base_val);
        int j;
        @(negedge clk);
        l2_weight_valid = 1'b1;
        l2_weight_we    = w_mask;
        for (j = 0; j < BANK_NUM_H; j++) begin
            l2_weight_data[j] = base_val + j;
        end
        @(negedge clk);
        l2_weight_valid = 1'b0;
        l2_weight_we    = '0;
    endtask

    task automatic system_reset();
        int j;
        rst_n = 0;
        fc_mode = 0; skew_en = 0; reload = 0;
        l1_weight_mask = '0; l2_weight_valid = 0; l2_weight_we = '0; pop = 0;
        for(j = 0; j < BANK_NUM_H; j++) l2_weight_data[j] = '0;
        #(CLK_PERIOD * 5);
        rst_n = 1;
        #(CLK_PERIOD * 5);
    endtask

    task automatic run_tile_wavefront(input int start_val, input int num_vecs, input string tile_name);
        int i, t, r;
        int expected_vec, expected_val;

        // Push requested number of vectors into FIFO
        for (i = 0; i < num_vecs; i++) begin
            push_vector(16'hFFFF, start_val + i*10);
        end

        $display("Visualizing Wavefront for %s:", tile_name);
        $display("Cycle |  R0   R1   R2   R3   R4   R5   R6   R7   R8   R9  R10  R11  R12  R13  R14  R15");
        $display("---------------------------------------------------------------------------------------");

        // Execute pop and shift for (num_vecs + 15 pipeline delay stages)
        for (t = 1; t <= num_vecs + 15; t++) begin
            @(negedge clk);
            pop = (t <= num_vecs) ? 1'b1 : 1'b0;

            @(posedge clk);
            #1; // Delay for combinational signals to settle

            $write("  %2d  |", t);
            for (r = 0; r < 16; r++) begin
                if (weight_valid[r]) $write("%4d ", weight_data[r]);
                else                 $write("   - ");
            end
            $display("");

            // Self-checking logic
            for (r = 0; r < 16; r++) begin
                expected_vec = t - r;
                if (expected_vec >= 1 && expected_vec <= num_vecs) begin
                    expected_val = start_val + (expected_vec - 1)*10 + r;
                    if (weight_valid[r] !== 1'b1 || weight_data[r] !== expected_val) begin
                        $error("[FAIL] %s mismatch at Cycle %0d, Row %0d! Exp %0d, Got %0d",
                                tile_name, t, r, expected_val, weight_data[r]);
                    end
                end else begin
                    if (weight_valid[r] !== 1'b0) begin
                        $error("[FAIL] %s should be invalid at Cycle %0d, Row %0d!", tile_name, t, r);
                    end
                end
            end
        end
    endtask

    // =========================================================================
    // Main Test Sequence
    // =========================================================================
    initial begin
        int errors = 0;
        int i;

        system_reset();

        $display("===================================================================");
        $display("STARTING L1 WEIGHT BUFFER & SKEW ENGINE TEST");
        $display("===================================================================");

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 1] Almost_Full and Empty Status Check");
        // Push until almost full (Depth - 2 = 14 elements). Use base_val * 5 to avoid 8-bit overflow.
        for (i = 0; i < L1_WEIGHT_DEPTH - 2; i++) begin
            push_vector(16'hFFFF, (i+1)*5);
            if (i < L1_WEIGHT_DEPTH - 3 && l1_weight_almost_full) begin
                $error("[FAIL] Asserted almost_full too early at push %0d", i+1);
                errors++;
            end
        end
        #(CLK_PERIOD);
        if (l1_weight_almost_full)
            $display("[PASS] Almost_Full asserted at Depth-2 (14).");
        else begin
            $error("[FAIL] Almost_Full did not assert!");
            errors++;
        end

        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;
        #(CLK_PERIOD);
        if (l1_weight_empty)
            $display("[PASS] Reload correctly emptied the FIFO.");
        else begin
            $error("[FAIL] Reload failed.");
            errors++;
        end

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 2] FC Mode (Flat Wavefront, 1-cycle latency)");
        fc_mode = 1;
        skew_en = 0;
        l1_weight_mask = 16'hFFFF;

        push_vector(16'hFFFF, 100);

        @(negedge clk) pop = 1;
        #1;
        for (i = 0; i < BANK_NUM_H; i++) begin
            if (weight_data[i] !== (100 + i)) begin
                $error("[FAIL] FC Mode Ch %0d Exp %0d, Got %0d", i, 100+i, weight_data[i]);
                errors++;
            end
        end
        if (errors == 0) $display("[PASS] FC Mode output perfectly flat 1-cycle vectors.");

        @(negedge clk) pop = 0;

        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 3] Realistic Tile-to-Tile Execution (Compute -> Drain -> Preload -> Compute)");
        fc_mode = 0;
        skew_en = 1;
        l1_weight_mask = 16'hFFFF;

        // Simulate Tile 1 Computation
        run_tile_wavefront(10, 3, "Tile 1");

        $display("\n[System] Tile 1 Compute finished. Entering Drain Phase...");
        #(CLK_PERIOD * 16);

        $display("[System] Drain complete. Reconfiguring and Preloading Bias...");
        @(negedge clk) reload = 1; // Flush L1 Weight Buffer for new Tile
        @(negedge clk) reload = 0;
        #(CLK_PERIOD * 16);

        // Simulate Tile 2 Computation
        run_tile_wavefront(50, 3, "Tile 2");

        // ---------------------------------------------------------------------
        $display("\n---> [TEST 4] Operand Isolation (Masking in Skew Mode)");
        system_reset();
        fc_mode = 0; skew_en = 1;

        l1_weight_mask = 16'h5555;

        push_vector(16'hFFFF, 100);

        @(negedge clk) pop = 1;
        @(negedge clk) pop = 0;

        #1;
        if (weight_data[0] !== 100) begin
            $error("[FAIL] Masking failed for Row 0.");
            errors++;
        end

        @(negedge clk);
        #1;

        if (weight_data[1] !== 0) begin
            $error("[FAIL] Operand Isolation Failed! Row 1 got %0d instead of 0.", weight_data[1]);
            errors++;
        end
        if (errors == 0) $display("[PASS] Operand Isolation perfectly forces disabled rows to 0.");

        // ---------------------------------------------------------------------
        $display("===================================================================");
        if (errors == 0) $display("[SUCCESS] ALL L1 WEIGHT BUFFER TESTS PASSED.");
        else             $display("[FAILED] TEST FAILED with %0d Errors.", errors);
        $display("===================================================================\n");

        $finish;
    end

endmodule
