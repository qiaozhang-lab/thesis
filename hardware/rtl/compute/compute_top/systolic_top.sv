/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-09 23:03:06
 * @LastEditTime: 2026-04-05 01:02:57
 * @LastEditors: Qiao Zhang
 * @Description: 16x16 Heterogeneous Systolic Array Top Module.
 *        Features:
 *        - Column 0: Hybrid PEs (fc_pe) supporting both FC and CONV modes.
 *        - Columns 1-15: Optimized PEs (conv_pe) for CONV only, with clock-gating.
 *        - Vertical Daisy-chain: 32-bit draining path for results and serial bias injection.
 * @FilePath: /thesis/hardware/rtl/compute/compute_top/systolic_top.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module systolic_top #(
    parameter int ARRAY_H = 16, // Array Height
    parameter int ARRAY_W = 16, // Array Width
    parameter int INT_W   = 8,  // Input Data Bit-width
    parameter int ACC_W   = 32  // Accumulation/Result Bit-width
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Control Signals
    input  logic                        fc_mode_i,           // 1: Fully-Connected Mode, 0: CONV Mode
    input  logic                        preload_global_i,    // Trigger weight preloading
    input  logic [ARRAY_W-1:0]          drain_en_i,          // Enable vertical draining per column

    // Data Inputs
    input  logic signed [INT_W-1:0]     broadcast_feature_i, // Global feature broadcast for FC mode
    input  logic signed [ACC_W-1:0]     bias_serial_i,       // Serial bias input injected from the top

    // West Boundary (IFMap / Features)
    input  logic                        din_west_valid_i [ARRAY_H],
    input  logic signed [INT_W-1:0]     din_west_data_i  [ARRAY_H],
    output logic                        din_west_ready_o [ARRAY_H],

    // North Boundary (Weights)
    input  logic                        din_north_valid_i [ARRAY_W],
    input  logic signed [INT_W-1:0]     din_north_data_i  [ARRAY_W],
    output logic                        din_north_ready_o [ARRAY_W],

    // East Boundary (Data Pass-through)
    output logic                        dout_east_valid_o [ARRAY_H],
    output logic signed [INT_W-1:0]     dout_east_data_o  [ARRAY_H],
    input  logic                        dout_east_ready_i [ARRAY_H],

    // South Boundary (Data Pass-through)
    output logic                        dout_south_valid_o[ARRAY_W],
    output logic signed [INT_W-1:0]     dout_south_data_o [ARRAY_W],
    input  logic                        dout_south_ready_i[ARRAY_W],

    // Drained Results (Output from the bottom of the daisy chain)
    output logic signed [ACC_W-1:0]     drain_out_o       [ARRAY_W]
);

    // -------------------------------------------------------------------------
    // Clock Gating Logic
    // -------------------------------------------------------------------------
    // To save power, columns 1-15 are gated during FC mode unless draining is active.
    logic clk_en, clk_en_latch;
    logic clk_gated_cols;

    assign clk_en = (~fc_mode_i) | drain_en_i[ARRAY_W-1];

    always_latch begin
        if (!clk_i) clk_en_latch <= clk_en;
    end

    assign clk_gated_cols = clk_i & clk_en_latch;

    // -------------------------------------------------------------------------
    // Internal Interconnects
    // -------------------------------------------------------------------------
    // Stream interfaces for horizontal and vertical PE communication
    stream_if h_inter[ARRAY_H * (ARRAY_W + 1)] ();
    stream_if v_inter[(ARRAY_H + 1) * ARRAY_W] ();

    // Daisy chain for bias injection (top-to-bottom) and result draining
    logic signed [ACC_W-1:0] drain_chain [ARRAY_H+1][ARRAY_W];

    // -------------------------------------------------------------------------
    // Boundary Mapping
    // -------------------------------------------------------------------------
    genvar r, c;
    generate
        // Vertical Drain Chain Boundaries
        for (c = 0; c < ARRAY_W; c++) begin : gen_drain_boundary
            assign drain_chain[0][c] = bias_serial_i; // Top-most injection
            assign drain_out_o[c]    = drain_chain[ARRAY_H][c];
        end

        // West & East Boundaries
        for (r = 0; r < ARRAY_H; r++) begin : gen_h_boundary
            localparam int WEST_IDX = r * (ARRAY_W + 1);
            localparam int EAST_IDX = r * (ARRAY_W + 1) + ARRAY_W;

            // Map West Inputs
            assign h_inter[WEST_IDX].valid = din_west_valid_i[r];
            assign h_inter[WEST_IDX].data  = din_west_data_i[r];
            assign din_west_ready_o[r]     = h_inter[WEST_IDX].ready;

            // Map East Outputs
            assign dout_east_valid_o[r]    = h_inter[EAST_IDX].valid;
            assign dout_east_data_o[r]     = h_inter[EAST_IDX].data;
            assign h_inter[EAST_IDX].ready = dout_east_ready_i[r];
        end

        // North & South Boundaries
        for (c = 0; c < ARRAY_W; c++) begin : gen_v_boundary
            localparam int NORTH_IDX = c;
            localparam int SOUTH_IDX = ARRAY_H * ARRAY_W + c;

            // Map North Inputs
            assign v_inter[NORTH_IDX].valid = din_north_valid_i[c];
            assign v_inter[NORTH_IDX].data  = din_north_data_i[c];
            assign din_north_ready_o[c]     = v_inter[NORTH_IDX].ready;

            // Map South Outputs
            assign dout_south_valid_o[c]    = v_inter[SOUTH_IDX].valid;
            assign dout_south_data_o[c]     = v_inter[SOUTH_IDX].data;
            assign v_inter[SOUTH_IDX].ready = dout_south_ready_i[c];
        end
    endgenerate

    // -------------------------------------------------------------------------
    // PE Array Instantiation
    // -------------------------------------------------------------------------
    generate
        for (r = 0; r < ARRAY_H; r++) begin : row_gen
            for (c = 0; c < ARRAY_W; c++) begin : col_gen
                localparam int H_IDX_IN  = r * (ARRAY_W + 1) + c;
                localparam int H_IDX_OUT = r * (ARRAY_W + 1) + c + 1;
                localparam int V_IDX_IN  = r * ARRAY_W + c;
                localparam int V_IDX_OUT = (r + 1) * ARRAY_W + c;

                if (c == 0) begin : gen_fc_pe
                    // Column 0: Supports FC mode features
                    fc_pe #(
                        .INT_W(INT_W),
                        .ACC_W(ACC_W)
                    ) u_fc_pe (
                        .clk_i             (clk_i),
                        .rst_async_n_i     (rst_async_n_i),
                        .fc_mode_i         (fc_mode_i),
                        .broadcast_feature (broadcast_feature_i),
                        .preload_i         (preload_global_i),
                        .drain_en_i        (drain_en_i[c]),
                        .drain_in_i        (drain_chain[r][c]),
                        .drain_out_o       (drain_chain[r+1][c]),
                        .din_west          (h_inter[H_IDX_IN].slave),
                        .dout_east         (h_inter[H_IDX_OUT].master),
                        .din_north         (v_inter[V_IDX_IN].slave),
                        .dout_south        (v_inter[V_IDX_OUT].master)
                    );
                end else begin : gen_conv_pe
                    // Columns 1-15: Optimized for Convolution, supports Clock Gating
                    conv_pe #(
                        .INT_W(INT_W),
                        .ACC_W(ACC_W)
                    ) u_conv_pe (
                        .clk_i             (clk_gated_cols),
                        .rst_async_n_i     (rst_async_n_i),
                        .preload_i         (preload_global_i),
                        .drain_en_i        (drain_en_i[c]),
                        .drain_in_i        (drain_chain[r][c]),
                        .drain_out_o       (drain_chain[r+1][c]),
                        .din_west          (h_inter[H_IDX_IN].slave),
                        .dout_east         (h_inter[H_IDX_OUT].master),
                        .din_north         (v_inter[V_IDX_IN].slave),
                        .dout_south        (v_inter[V_IDX_OUT].master)
                    );
                end
            end
        end
    endgenerate

endmodule : systolic_top
