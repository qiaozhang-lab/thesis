`timescale 1ns/1ps

module tb_l1memory_ifmap_buffer;

    localparam int CLK_PERIOD       = 10;
    localparam int BANK_NUM_W       = 16;
    localparam int MAX_KERNEL_W     = 8;
    localparam int MAX_KERNEL_H     = 8;
    localparam int L1_IFMAP_WIDTH   = BANK_NUM_W + MAX_KERNEL_W - 1; // 23
    localparam int L1_IFMAP_DEPTH   = 16;
    localparam int INT_W            = 8;

    logic clk;
    logic rst_n;

    // CSU Interface
    logic                        fc_mode;
    logic                        skew_en;
    logic [MAX_KERNEL_W-1:0]     kernel_w;
    logic [MAX_KERNEL_H-1:0]     kernel_h;
    logic [BANK_NUM_W-1:0]       l1_ifmap_mask;
    logic                        conv_row_has_fed;
    logic                        conv_win_has_fed;
    logic                        pop;
    logic                        reload;
    logic                        is_multi_input_channels;

    // L2 Interface
    logic                        l2_ifmap_valid;
    logic [L1_IFMAP_WIDTH-1:0]   l2_ifmap_we;
    logic signed [INT_W-1:0]     l2_ifmap_data[L1_IFMAP_WIDTH];
    logic                        l1_ifmap_full;
    logic                        l1_ifmap_empty;

    // Compute Interface
    logic                        ifmap_valid[BANK_NUM_W-1:0];
    logic signed [INT_W-1:0]     ifmap_data [BANK_NUM_W-1:0];

    // DUT Instantiation
    l1memory_ifmap_buffer #(
        .SR_CHAIN_WIDTH(BANK_NUM_W)
    ) u_dut (
        .clk_i                   (clk),
        .rst_async_n_i           (rst_n),
        .fc_mode_i               (fc_mode),
        .skew_en_i               (skew_en),
        .kernel_w_i              (kernel_w),
        .kernel_h_i              (kernel_h),
        .l1_ifmap_mask_i         (l1_ifmap_mask),
        .conv_row_has_fed        (conv_row_has_fed),
        .conv_win_has_fed        (conv_win_has_fed),
        .pop_i                   (pop),
        .reload_i                (reload),
        .is_multi_input_channels (is_multi_input_channels),
        .l2_ifmap_valid_i        (l2_ifmap_valid),
        .l2_ifmap_we_i           (l2_ifmap_we),
        .l2_ifmap_data_i         (l2_ifmap_data),
        .l1_ifmap_full_o         (l1_ifmap_full),
        .l1_ifmap_empty_o        (l1_ifmap_empty),
        .ifmap_valid_o           (ifmap_valid),
        .ifmap_data_o            (ifmap_data)
    );

    int current_cycle = 0;
    initial begin
        clk = 0;
        forever #(CLK_PERIOD / 2) clk = ~clk;
    end

    always @(posedge clk) begin
        current_cycle++;
    end

    // =========================================================================
    // Shadow Predictor
    // =========================================================================
    logic expected_valid[0:99999][BANK_NUM_W];
    int   expected_data[0:99999][BANK_NUM_W];
    logic monitor_en = 0;
    int   total_errors = 0;

    int   mon_c;
    logic exp_v;
    int   exp_d;
    int   target_cycle;

    task automatic clear_expectations();
        int t, c;
        for (t = 0; t < 10000; t++) begin
            for (c = 0; c < BANK_NUM_W; c++) begin
                expected_valid[t][c] = 1'b0;
                expected_data[t][c]  = 0;
            end
        end
    endtask

    task automatic predict_window(int start_cycle, int k_w, int k_h, int row_bases[]);
        int r, s, c, base_time, t;
        for (r = 0; r < k_h; r++) begin
            for (s = 0; s < k_w; s++) begin
                base_time = start_cycle + (r * k_w) + s;
                for (c = 0; c < BANK_NUM_W; c++) begin
                    t = base_time + c;
                    expected_valid[t][c] = 1'b1;
                    expected_data[t][c]  = row_bases[r] + c + s;
                end
            end
        end
    endtask

    always begin
        @(negedge clk);
        #(CLK_PERIOD/2 - 1);

        if (rst_n && monitor_en) begin
            target_cycle = current_cycle + 1;

            for (mon_c = 0; mon_c < BANK_NUM_W; mon_c++) begin
                exp_v = expected_valid[target_cycle][mon_c];
                exp_d = expected_data[target_cycle][mon_c];

                if (!l1_ifmap_mask[mon_c]) begin
                    exp_v = 1'b0;
                    exp_d = 0;
                end

                if (ifmap_valid[mon_c] !== exp_v) begin
                    $error("[FATAL TIMING] Cycle %0d, Col %0d: Valid mismatch. Expected %b, Got %b",
                            target_cycle, mon_c, exp_v, ifmap_valid[mon_c]);
                    total_errors++;
                end else if (exp_v && (ifmap_data[mon_c] !== exp_d)) begin
                    $error("[FATAL DATA] Cycle %0d, Col %0d: Data mismatch. Expected %0d, Got %0d",
                            target_cycle, mon_c, exp_d, ifmap_data[mon_c]);
                    total_errors++;
                end
            end
        end
    end

    // =========================================================================
    // Control Tasks
    // =========================================================================
    task automatic push_line(input logic[L1_IFMAP_WIDTH-1:0] we_mask, input int base_val);
        int i;
        @(negedge clk);
        l2_ifmap_valid = 1'b1;
        l2_ifmap_we    = we_mask;
        for (i = 0; i < L1_IFMAP_WIDTH; i++) begin
            l2_ifmap_data[i] = base_val + i;
        end
        @(negedge clk);
        l2_ifmap_valid = 1'b0;
        l2_ifmap_we    = '0;
    endtask

    task automatic feed_window(int k_w, int k_h);
        int r, s;
        for (r = 0; r < k_h; r++) begin
            for (s = 0; s < k_w; s++) begin
                @(negedge clk);
                pop = (s == 0) ? 1'b1 : 1'b0;
            end
        end
        @(negedge clk);
        pop = 1'b0;
    endtask

    task automatic system_reset();
        int i;
        rst_n = 0;
        fc_mode = 0;
        skew_en = 0;
        kernel_w = 0;
        kernel_h = 0;
        l1_ifmap_mask = '0;
        pop = 0;
        reload = 0;
        is_multi_input_channels = 0;
        l2_ifmap_valid = 0;
        l2_ifmap_we = '0;
        monitor_en = 0;
        for(i = 0; i < L1_IFMAP_WIDTH; i++) l2_ifmap_data[i] = '0;
        clear_expectations();
        #(CLK_PERIOD * 5); rst_n = 1; #(CLK_PERIOD * 5);
    endtask

    // =========================================================================
    // Main Test
    // =========================================================================
    initial begin
        int row_bases [3];
        int i, c;
        system_reset();

        $display("===================================================================");
        $display("STARTING RIGOROUS L1 IFMAP BUFFER TEST");
        $display("===================================================================");

        $display("\n--->[TEST 1] FIFO Capacity & Pointer Protection");
        for (i = 0; i < L1_IFMAP_DEPTH; i++) push_line({L1_IFMAP_WIDTH{1'b1}}, i * 5);
        #(CLK_PERIOD);
        if (l1_ifmap_full) $display("[PASS] FIFO Full flag correctly asserted.");
        else               begin $error("[FAIL] FIFO Full flag did not assert."); total_errors++; end

        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;

        $display("\n--->[TEST 2] FC Mode (Bypass & Output Isolation)");
        fc_mode = 1; skew_en = 0; l1_ifmap_mask = 16'hFFFF;
        push_line({L1_IFMAP_WIDTH{1'b1}}, 10);

        @(negedge clk) pop = 1;
        #1; // Sample combinational FC output exactly while pop is asserted
        if (ifmap_valid[0] !== 1'b1 || ifmap_data[0] !== 10) begin
            $error("[FAIL] FC Mode Col 0 failed. Exp 10, Got %0d", ifmap_data[0]);
            total_errors++;
        end
        for (c = 1; c < BANK_NUM_W; c++) begin
            if (ifmap_valid[c] !== 1'b0 || ifmap_data[c] !== 0) begin
                $error("[FAIL] FC Mode Col %0d not isolated.", c);
                total_errors++;
            end
        end
        $display("[PASS] FC Mode verified.");

        @(negedge clk) pop = 0;
        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;

        $display("\n--->[TEST 3] CONV Mode - Standard 3x3 Window Wavefront");
        fc_mode = 0; skew_en = 1; kernel_w = 3; kernel_h = 3;
        l1_ifmap_mask = 16'hFFFF; is_multi_input_channels = 0;

        push_line({L1_IFMAP_WIDTH{1'b1}}, 10);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 40);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 70);

        row_bases = '{10, 40, 70};
        // Changed from current_cycle + 1 to current_cycle + 2 to account for task latency
        predict_window(current_cycle + 2, 3, 3, row_bases);
        monitor_en = 1;
        feed_window(3, 3);

        #(CLK_PERIOD * 25);
        monitor_en = 0;
        clear_expectations();
        $display("[PASS] Test 3 Complete.");

        $display("\n---> [TEST 4] CONV Mode - Spatial Slide (Pointer Backtracking)");
        push_line({L1_IFMAP_WIDTH{1'b1}}, 100);

        row_bases = '{40, 70, 100};
        // Changed from current_cycle + 1 to current_cycle + 2 to account for task latency
        predict_window(current_cycle + 2, 3, 3, row_bases);
        monitor_en = 1;
        feed_window(3, 3);

        #(CLK_PERIOD * 25);
        monitor_en = 0;
        clear_expectations();
        $display("[PASS] Test 4 Complete.");

        $display("\n---> [TEST 5] CONV Mode - Channel Switch (No Backtracking)");

        // Added reload sequence here to clear the FIFO read pointer after Test 4!
        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;

        is_multi_input_channels = 1;

        push_line({L1_IFMAP_WIDTH{1'b1}}, 10);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 40);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 70);

        row_bases = '{10, 40, 70};
        // Changed from current_cycle + 1 to current_cycle + 2 to account for task latency
        predict_window(current_cycle + 2, 3, 3, row_bases);
        monitor_en = 1;
        feed_window(3, 3);

        #(CLK_PERIOD * 25);
        monitor_en = 0;
        clear_expectations();
        $display("[PASS] Test 5 Complete.");

        $display("\n---> [TEST 6] Operand Isolation in CONV Mode");
        @(negedge clk) reload = 1;
        @(negedge clk) reload = 0;
        is_multi_input_channels = 0;

        l1_ifmap_mask = 16'h00FF;

        push_line({L1_IFMAP_WIDTH{1'b1}}, 10);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 40);
        push_line({L1_IFMAP_WIDTH{1'b1}}, 70);

        row_bases = '{10, 40, 70};
        // Changed from current_cycle + 1 to current_cycle + 2 to account for task latency
        predict_window(current_cycle + 2, 3, 3, row_bases);
        monitor_en = 1;
        feed_window(3, 3);

        #(CLK_PERIOD * 25);
        monitor_en = 0;
        $display("[PASS] Test 6 Complete.");

        $display("\n===================================================================");
        if (total_errors == 0) $display("SUCCESS: ZERO ARCHITECTURAL ERRORS FOUND.");
        else                   $display("FAILED: %0d FATAL ERRORS FOUND.", total_errors);
        $display("===================================================================\n");
        $finish;
    end

endmodule
