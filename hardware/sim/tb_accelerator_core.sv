/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-23
 * @Description: Joint Verification Testbench for Complete Accelerator Core.
 *               - [FIXED] Removed non-existent ofmap_req_* ports in instantiation.
 *               - [FIXED] Robust Unaligned AXI Reader for On-the-fly Line Buffering.
 *               - [FIXED] Smart De-Tiling & Endian-safe HWC to CHW Golden Checker.
 *               - Executes hardware-in-the-loop simulation for Layer 1 (MNIST).
 * @FilePath: /thesis/hardware/sim/tb_accelerator_core.sv
 */

`timescale 1ns/1ps

module tb_accelerator_core;

    localparam int CLK_PERIOD = 10;
    localparam int AXI_ADDR_W = 32;
    localparam int L2_ADDR_W  = 10;
    localparam int ARRAY_H    = 16;
    localparam int ARRAY_W    = 16;
    localparam int INT_W      = 8;
    localparam int ACC_W      = 32;

    localparam int IFMAP_BYTE_W = 16;
    localparam int BIAS_BYTE_W  = 64;

    // =========================================================================
    // Virtual External DRAM
    // =========================================================================
    logic[ARRAY_W*INT_W-1:0] dram_ifmap[0:1023];
    logic[ARRAY_H*INT_W-1:0] dram_weight[0:1023];
    logic[ARRAY_H*ACC_W-1:0] dram_bias[0:15];
    logic[ARRAY_W*INT_W-1:0] dram_ofmap[0:1023];
    logic[ARRAY_W*INT_W-1:0] golden_ofmap[0:1023];

    initial begin
        for(int i=0; i<1024; i++) dram_ofmap[i] = '0;
        $readmemh("debug_data_l1/ifmap.hex",        dram_ifmap);
        $readmemh("debug_data_l1/weight.hex",       dram_weight);
        $readmemh("debug_data_l1/bias.hex",         dram_bias);
        $readmemh("debug_data_l1/ofmap_golden.hex", golden_ofmap);
        $display("[Sys] External DRAM Loaded with Python Golden Data.");
    end

    // =========================================================================
    // Unaligned AXI Reader (Crucial for IFMap Sliding Window overlaps)
    // =========================================================================
    function logic[127:0] read_unaligned_128(
        input logic [31:0] addr,
        input logic [127:0] mem [0:1023]
    );
        int word_idx;
        int byte_off;
        logic [255:0] window;
        logic [127:0] lo_word;
        logic [127:0] hi_word;

        word_idx = addr / 16;
        byte_off = addr % 16;

        if (word_idx >= 0 && word_idx <= 1023) begin
            lo_word = mem[word_idx];
        end else begin
            lo_word = '0;
        end

        if ((word_idx + 1) >= 0 && (word_idx + 1) <= 1023) begin
            hi_word = mem[word_idx + 1];
        end else begin
            hi_word = '0;
        end

        window = {hi_word, lo_word};
        window = window >> (byte_off * 8);

        return window[127:0];
    endfunction

    // =========================================================================
    // System Signals
    // =========================================================================
    logic clk, rst_n;

    logic layer_swap, spill_en;
    logic ifmap_ping_active, ofmap_ping_active, weight_ping_active, bias_ping_active;
    logic ifmap_start, ofmap_start, weight_start, bias_start;
    logic ifmap_done, ofmap_done, weight_done, bias_done;

    logic [15:0] tb_req_h, tb_req_w, tb_req_c;

    logic fc_mode; logic[INT_W-1:0] broadcast_feature;
    logic [7:0] kernel_k, img_w, out_dim; logic[15:0] c_in;
    logic start_compute_pulse, mac_done_pulse;
    logic preload, drain_en;
    logic has_relu, has_scale;
    logic[INT_W-1:0] shift_num;
    logic pool_en, pool_type;

    logic                     int_ifmap_valid[ARRAY_W-1:0];
    logic signed[INT_W-1:0]  int_ifmap_data[ARRAY_W-1:0];
    logic                     int_weight_valid[ARRAY_H-1:0];
    logic signed[INT_W-1:0]  int_weight_data[ARRAY_H-1:0];
    logic                     int_bias_valid;
    logic signed[ACC_W-1:0]  int_bias_data   [ARRAY_H-1:0];
    logic                     int_drain_trigger;

    logic                     comp_ofmap_we;
    logic[L2_ADDR_W-1:0]     comp_ofmap_addr;
    logic[ARRAY_W*INT_W-1:0] comp_ofmap_wdata;
    logic signed[INT_W-1:0]  compute_final_array [ARRAY_W-1:0];

    logic dram_ifmap_req_valid;  logic[AXI_ADDR_W-1:0] dram_ifmap_req_addr;
    logic dram_weight_req_valid; logic[AXI_ADDR_W-1:0] dram_weight_req_addr;
    logic dram_bias_req_valid;   logic[AXI_ADDR_W-1:0] dram_bias_req_addr;
    logic dram_ofmap_req_valid;  logic[AXI_ADDR_W-1:0] dram_ofmap_req_addr;
    logic[ARRAY_W*INT_W-1:0]    dram_ofmap_req_wdata;

    logic dram_ifmap_resp_valid;  logic[ARRAY_W*INT_W-1:0] dram_ifmap_resp_data;
    logic dram_weight_resp_valid; logic[ARRAY_H*INT_W-1:0] dram_weight_resp_data;
    logic dram_bias_resp_valid;   logic[ARRAY_H*ACC_W-1:0] dram_bias_resp_data;

    // ================= AXI RESPONSE PIPELINE =================
    logic                        ifmap_req_valid_q;
    logic [AXI_ADDR_W-1:0]       ifmap_req_addr_q;
    logic                        weight_req_valid_q;
    logic[AXI_ADDR_W-1:0]       weight_req_addr_q;
    logic                        bias_req_valid_q;
    logic [AXI_ADDR_W-1:0]       bias_req_addr_q;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dram_ifmap_resp_valid   <= 1'b0;
            dram_weight_resp_valid  <= 1'b0;
            dram_bias_resp_valid    <= 1'b0;

            dram_ifmap_resp_data    <= '0;
            dram_weight_resp_data   <= '0;
            dram_bias_resp_data     <= '0;

            ifmap_req_valid_q       <= 1'b0;
            weight_req_valid_q      <= 1'b0;
            bias_req_valid_q        <= 1'b0;

            ifmap_req_addr_q        <= '0;
            weight_req_addr_q       <= '0;
            bias_req_addr_q         <= '0;
        end else begin
            // ======== VALID PIPELINE ========
            dram_ifmap_resp_valid   <= ifmap_req_valid_q;
            dram_weight_resp_valid  <= weight_req_valid_q;
            dram_bias_resp_valid    <= bias_req_valid_q;

            // ======== DATA RETURN ========
            if (ifmap_req_valid_q) begin
                dram_ifmap_resp_data <= read_unaligned_128(ifmap_req_addr_q, dram_ifmap);
            end

            if (weight_req_valid_q) begin
                dram_weight_resp_data <= dram_weight[weight_req_addr_q >> 4]; // /16
            end

            if (bias_req_valid_q) begin
                dram_bias_resp_data <= dram_bias[bias_req_addr_q >> 6]; // /64
            end

            // ======== REQUEST LATCH ========
            ifmap_req_valid_q  <= dram_ifmap_req_valid;
            weight_req_valid_q <= dram_weight_req_valid;
            bias_req_valid_q   <= dram_bias_req_valid;

            if (dram_ifmap_req_valid)
                ifmap_req_addr_q  <= dram_ifmap_req_addr;

            if (dram_weight_req_valid)
                weight_req_addr_q <= dram_weight_req_addr;

            if (dram_bias_req_valid)
                bias_req_addr_q   <= dram_bias_req_addr;
        end
    end

    generate
        for (genvar i = 0; i < ARRAY_W; i++) begin : gen_wb_pack
            assign comp_ofmap_wdata[i*INT_W +: INT_W] = compute_final_array[i];
        end
    endgenerate

    // =========================================================================
    // Modules Instantiation
    // =========================================================================
    memory_top u_memory_top (
        .clk_i                 (clk),
        .rst_async_n_i         (rst_n),
        .layer_swap_i          (layer_swap),
        .ifmap_ping_active_i   (ifmap_ping_active),
        .ofmap_ping_active_i   (ofmap_ping_active),
        .weight_ping_active_i  (weight_ping_active),
        .bias_ping_active_i    (bias_ping_active),
        .spill_en_i            (spill_en),

        .ifmap_start_i         (ifmap_start),  .ifmap_done_o (ifmap_done),
        .weight_start_i        (weight_start), .weight_done_o(weight_done),
        .bias_start_i          (bias_start),   .bias_done_o  (bias_done),
        .ofmap_start_i         (ofmap_start),  .ofmap_done_o (ofmap_done),

        .fc_mode_i             (fc_mode),
        .broadcast_feature_i   (broadcast_feature),
        .kernel_k_i            (kernel_k),
        .c_in_i                (c_in),
        .img_w_i               (img_w),
        .out_dim_i             (out_dim),
        .start_compute_pulse_i (start_compute_pulse),
        .mac_done_pulse_o      (mac_done_pulse),

        // L2 IFMap 和 OFMap 的边界共享这三个寄存器输入
        .ifmap_req_h_size_i(tb_req_h),
        .ifmap_req_w_size_i(tb_req_w),
        .ifmap_req_c_size_i(tb_req_c),
        .ifmap_orig_h_start_i(16'd0), .ifmap_orig_w_start_i(16'd0),
        .ifmap_img_h_max_i(16'd28), .ifmap_img_w_max_i(16'd28),
        .ifmap_dram_base_addr_i(32'h0),
        .ifmap_stride_w_i(32'd1),
        .ifmap_stride_h_i(32'd28),

        .weight_dram_base_addr_i(32'h0), .weight_req_length_i(10'd25),
        .bias_dram_base_addr_i(32'h0),   .bias_req_length_i(10'd1),

        .ofmap_dram_base_addr_i(32'h1000),
        .ofmap_stride_w_i(32'd16), .ofmap_stride_h_i(32'd0),

        .dram_ifmap_req_valid_o(dram_ifmap_req_valid), .dram_ifmap_req_addr_o(dram_ifmap_req_addr),
        .dram_ifmap_req_ready_i(1'b1), .dram_ifmap_resp_valid_i(dram_ifmap_resp_valid),
        .dram_ifmap_resp_data_i(dram_ifmap_resp_data), .dram_ifmap_resp_ready_o(),

        .dram_weight_req_valid_o(dram_weight_req_valid), .dram_weight_req_addr_o(dram_weight_req_addr),
        .dram_weight_req_ready_i(1'b1), .dram_weight_resp_valid_i(dram_weight_resp_valid),
        .dram_weight_resp_data_i(dram_weight_resp_data), .dram_weight_resp_ready_o(),

        .dram_bias_req_valid_o(dram_bias_req_valid), .dram_bias_req_addr_o(dram_bias_req_addr),
        .dram_bias_req_ready_i(1'b1), .dram_bias_resp_valid_i(dram_bias_resp_valid),
        .dram_bias_resp_data_i(dram_bias_resp_data), .dram_bias_resp_ready_o(),

        .dram_ofmap_req_valid_o(dram_ofmap_req_valid), .dram_ofmap_req_addr_o(dram_ofmap_req_addr),
        .dram_ofmap_req_wdata_o(dram_ofmap_req_wdata), .dram_ofmap_req_ready_i(1'b1),

        .ifmap_valid_o       (int_ifmap_valid),   .ifmap_data_o (int_ifmap_data),
        .weight_valid_o      (int_weight_valid),  .weight_data_o(int_weight_data),
        .bias_valid_o        (int_bias_valid),    .bias_data_o  (int_bias_data),
        .l1_array_drain_en_o (int_drain_trigger),

        .compute_ofmap_we_i  (comp_ofmap_we),
        .compute_ofmap_addr_i(comp_ofmap_addr),
        .compute_ofmap_wdata_i(comp_ofmap_wdata)
    );

    always_ff @(posedge clk or negedge rst_n) begin
        if(!rst_n) comp_ofmap_addr <= '0;
        else if (comp_ofmap_we) comp_ofmap_addr <= comp_ofmap_addr + 1;
    end

    always @(posedge clk) begin
        if (dram_ofmap_req_valid) dram_ofmap[(dram_ofmap_req_addr - 32'h1000)/IFMAP_BYTE_W] <= dram_ofmap_req_wdata;
    end

    compute_top u_compute_top (
        .clk_i              (clk),
        .rst_async_n_i      (rst_n),
        .fc_mode_i          (fc_mode),
        .broadcast_feature_i(broadcast_feature),
        .preload_i          (preload),
        .bias_i             (int_bias_data),
        .drain_en_i         (int_drain_trigger),
        .din_west_valid_i   (int_weight_valid),
        .din_west_data_i    (int_weight_data),
        .din_west_ready_o   (),
        .din_north_valid_i  (int_ifmap_valid),
        .din_north_data_i   (int_ifmap_data),
        .din_north_ready_o  (),
        .has_relu_i         (has_relu),
        .has_scale_i        (has_scale),
        .shift_num_i        (shift_num),
        .pool_en_i          (pool_en),
        .pool_type_i        (pool_type),
        .final_valid_o      (comp_ofmap_we),
        .final_data_o       (compute_final_array)
    );

    initial begin
        clk = 0;
        forever #(CLK_PERIOD / 2) clk = ~clk;
    end

    // =========================================================================
    // Python Golden Helpers (Endian-Safe Extraction)
    // =========================================================================
    function logic [7:0] get_golden_byte(int byte_idx);
        int w = byte_idx / 16;
        int b = byte_idx % 16;
        // 【关键修复】由于 Python 预先进行了 `chunk[::-1]` 且 $readmemh 按 LSB 载入最后端字节
        // SystemVerilog 的 w[b*8 +: 8] 就是实际意义上的原始 byte，无需再次使用 (15-b) 作双重反转
        return golden_ofmap[w][ b*8 +: 8 ];
    endfunction

    function logic [7:0] get_spilled_byte(int w, int px);
        return dram_ofmap[w][ px*8 +: 8 ];
    endfunction

    // =========================================================================
    // Accelerator Main Control Flow
    // =========================================================================
    initial begin
        rst_n = 0;
        ifmap_ping_active = 0; ofmap_ping_active = 0; weight_ping_active = 0; bias_ping_active = 0;
        layer_swap = 0; spill_en = 1;
        ifmap_start = 0; weight_start = 0; bias_start = 0; ofmap_start = 0;
        fc_mode = 0; kernel_k = 5; img_w = 28; out_dim = 24; c_in = 1;
        start_compute_pulse = 0; preload = 0;
        has_relu = 1; has_scale = 1; shift_num = 2; pool_en = 0;

        tb_req_h = 1; tb_req_w = 1; tb_req_c = 1;

        #(CLK_PERIOD * 5);
        rst_n = 1;
        #(CLK_PERIOD * 5);

        $display("\n===========================================================");
        $display(" 🚀 STARTING END-TO-END MNIST CONV1 ACCELERATION TASK");
        $display("===========================================================");

        $display("[Time %0t] Phase 1: DMA Fetching IFMap, Weights, Biases...", $time);
        ifmap_ping_active=0; weight_ping_active=0; bias_ping_active=0;

        tb_req_h = 1; tb_req_w = 49; tb_req_c = 1;

        @(negedge clk);
        ifmap_start = 1; weight_start = 1; bias_start = 1;
        @(negedge clk);
        ifmap_start = 0; weight_start = 0; bias_start = 0;

        fork
            wait(ifmap_done);
            wait(weight_done);
            wait(bias_done);
        join
        $display("[Time %0t] Phase 1 Complete. SRAMs loaded linearly.", $time);
        #(CLK_PERIOD * 2);

        ifmap_ping_active=1; weight_ping_active=1; bias_ping_active=1;
        ofmap_ping_active=0;

        $display("[Time %0t] Phase 2: Serial Bias Array Preloading...", $time);
        @(negedge clk) preload = 1;
        @(negedge clk) preload = 0;
        #(CLK_PERIOD * 16);
        $display("[Time %0t] Phase 2 Complete. Array Initialized.", $time);

        $display("[Time %0t] Phase 3: Start Compute Emission...", $time);
        @(negedge clk) start_compute_pulse = 1;
        @(negedge clk) start_compute_pulse = 0;

        wait(mac_done_pulse);
        $display("[Time %0t] Phase 3 Complete. MAC Array Finished Computing.", $time);

        $display("[Time %0t] Phase 4: Spilling L2 OFMap to AXI DRAM...", $time);
        ofmap_ping_active=1;

        tb_req_h = 1; tb_req_w = 768; tb_req_c = 1;

        @(negedge clk) ofmap_start = 1;
        @(negedge clk) ofmap_start = 0;
        wait(ofmap_done);
        #(CLK_PERIOD * 5);

        $display("\n===========================================================");
        $display(" 📊 EVALUATION: Data Integrity Verification");
        $display("===========================================================");

        begin
            int errors_found;
            int w_idx, px_idx;
            int t_y_val, t_x_val, rem_val, oc_rev_val, oc_val;
            int x_coord, y_coord, c_chan;
            int python_idx;
            logic [7:0] expected_val;
            logic [7:0] actual_val;

            errors_found = 0;

            for (w_idx = 0; w_idx < 768; w_idx++) begin
                t_y_val    = w_idx / 32;
                rem_val    = w_idx % 32;
                t_x_val    = rem_val / 16;
                oc_rev_val = rem_val % 16;
                oc_val     = 15 - oc_rev_val; // 硬件从 PE Row 15 开始排空

                for (px_idx = 0; px_idx < 16; px_idx++) begin
                    x_coord = t_x_val * 16 + px_idx;
                    y_coord = t_y_val;
                    c_chan  = oc_val;

                    if (x_coord < 24 && y_coord < 24) begin
                        python_idx   = y_coord * (24 * 16) + x_coord * 16 + c_chan;
                        expected_val = get_golden_byte(python_idx);
                        actual_val   = get_spilled_byte(w_idx, px_idx);

                        if (actual_val !== expected_val) begin
                            if (errors_found < 20) begin
                                $error("    [FAIL] Pixel (Y=%0d, X=%0d, Ch=%0d): Exp %0h, Got %0h",
                                       y_coord, x_coord, c_chan, expected_val, actual_val);
                            end
                            errors_found++;
                        end
                    end
                end
            end

            if (errors_found == 0) begin
                $display("\n   🎉🎉 GRAND CONGRATULATIONS! 🎉🎉");
                $display("   The End-to-End System is FLAWLESS.");
                $display("   Python Model == External DRAM Memory Dump.");
            end else begin
                $display("\n   ❌ Found %0d data integrity mismatches.", errors_found);
            end
        end
        $finish;
    end

endmodule : tb_accelerator_core
