/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-14 11:28:59
 * @LastEditTime: 2026-03-29 16:54:32
 * @LastEditors: Qiao Zhang
 * @Description:Streaming Pooling Engine (SPE).
 *               Performs 2x2 Max/Avg pooling on-the-fly.
 *               Includes horizontal (intra-row) and vertical (inter-row) stages.
 *               Features Operand Isolation for zero dynamic power in bypass mode.
 * @FilePath: /thesis/hardware/rtl/compute/pooling/streaming_pool.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module streaming_pool #(
    parameter int ARRAY_W = 16, // Input vector width (16 pixels)
    parameter int DATA_W  = 8   // 8-bit quantized data
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Config from CSR
    input  logic                        pool_en_i,   // 1: Enable Pooling, 0: Bypass
    input  logic                        pool_type_i, // 0: Max Pooling, 1: Avg Pooling

    // Input from De-skew FIFOs
    input  logic                        valid_i,
    input  logic signed [DATA_W-1:0]    data_i[ARRAY_W],

    // Output to L2 OFMap Buffer
    output logic                        valid_o,
    // The output bus remains ARRAY_W width for bypass mode.
    // In pool mode, only the lower ARRAY_W/2 (e.g., 0~7) are valid.
    output logic signed [DATA_W-1:0]    data_o [ARRAY_W]
);

    localparam int HALF_W = ARRAY_W / 2;

    // ====================================================================
    // 0. Operand Isolation (Power Saving Technique)
    // ====================================================================
    // If pooling is disabled, freeze the inputs to 0.
    // This prevents the comparators/adders from toggling, saving dynamic power.
    logic signed [DATA_W-1:0] iso_data [ARRAY_W];
    always_comb begin
        for (int i = 0; i < ARRAY_W; i++) begin
            iso_data[i] = pool_en_i ? data_i[i] : '0;
        end
    end

    // ====================================================================
    // 1. Stage 1: Horizontal Pooling (Intra-row, Combinational)
    // ====================================================================
    // Reduces 16 pixels to 8 pixels horizontally
    logic signed[DATA_W-1:0] h_pool [HALF_W];

    always_comb begin
        for (int i = 0; i < HALF_W; i++) begin
            if (pool_type_i == 1'b0) begin
                // --- Max Pooling ---
                h_pool[i] = (iso_data[2*i] > iso_data[2*i+1]) ? iso_data[2*i] : iso_data[2*i+1];
            end else begin
                // --- Average Pooling ---
                // Add 1 bit to avoid overflow, then arithmetic right shift
                automatic logic signed[DATA_W:0] sum_h;
                sum_h = iso_data[2*i] + iso_data[2*i+1];
                h_pool[i] = sum_h[DATA_W:1]; // Equivalent to >>> 1
            end
        end
    end

    // ====================================================================
    // 2. Stage 2: Line Buffer & Row State Machine
    // ====================================================================
    logic                       even_row_reg;
    logic signed [DATA_W-1:0]   line_buffer[HALF_W];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : row_fsm
        if (!rst_async_n_i) begin
            even_row_reg <= 1'b1; // Reset to EVEN row expectation
            for (int i = 0; i < HALF_W; i++) line_buffer[i] <= '0;
        end else begin
            if (!pool_en_i) begin
                even_row_reg <= 1'b1; // Keep reset state if bypassed
            end else if (valid_i) begin
                if (even_row_reg) begin
                    // Store horizontal result of the EVEN row into Line Buffer
                    line_buffer  <= h_pool;
                    even_row_reg <= 1'b0; // Next valid row will be ODD
                end else begin
                    // Processed ODD row, go back to EVEN
                    even_row_reg <= 1'b1;
                end
            end
        end
    end : row_fsm

    // ====================================================================
    // 3. Stage 3: Vertical Pooling (Inter-row, Combinational)
    // ====================================================================
    logic signed[DATA_W-1:0] v_pool [HALF_W];

    always_comb begin
        for (int i = 0; i < HALF_W; i++) begin
            if (pool_type_i == 1'b0) begin
                // --- Max Pooling ---
                v_pool[i] = (h_pool[i] > line_buffer[i]) ? h_pool[i] : line_buffer[i];
            end else begin
                // --- Average Pooling ---
                automatic logic signed [DATA_W:0] sum_v;
                sum_v = h_pool[i] + line_buffer[i];
                v_pool[i] = sum_v[DATA_W:1];
            end
        end
    end

    // ====================================================================
    // 4. Output MUX (Bypass vs Pooling)
    // ====================================================================
    always_comb begin
        if (!pool_en_i) begin
            // Transparent Bypass Mode
            valid_o = valid_i;
            data_o  = data_i;
        end else begin
            // Pooling Mode: Valid ONLY when the ODD row arrives
            valid_o = valid_i && (!even_row_reg);

            // Map the pooled 8 pixels to the lower half of the bus
            for (int i = 0; i < HALF_W; i++) begin
                data_o[i] = v_pool[i];
            end

            // Zero-pad the upper half of the bus (unused in pooling)
            for (int i = HALF_W; i < ARRAY_W; i++) begin
                data_o[i] = '0;
            end
        end
    end

endmodule : streaming_pool
