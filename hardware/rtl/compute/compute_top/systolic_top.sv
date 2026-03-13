/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-11
 * @Description: 16x16 Heterogeneous Systolic Array Top.
 *               Col 0 uses fc_pe (supports FC & CONV).
 *               Col 1~15 use conv_pe (CONV only, clock-gated in FC mode).
 *               [UPDATED] Replaced 2D result probe with 32-bit Vertical Daisy-chain Draining!
 * @FilePath: /thesis/hardware/rtl/compute/compute_top/systolic_top.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module systolic_top #(
    parameter int ARRAY_H = MATRIX_H,
    parameter int ARRAY_W = MATRIX_W,
    parameter int INT_W   = 8 ,
    parameter int ACC_W   = 32
)(
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,
    input  logic                                fc_mode_i,
    input  logic signed [INT_W-1:0]             broadcast_feature_i,
    input  logic                                preload_i,
    input  logic signed [ACC_W-1:0]             bias_i [ARRAY_H-1:0],
    input  logic                                drain_en_i,

    input  logic                                din_west_valid_i [ARRAY_H-1:0],
    input  logic signed [INT_W-1:0]             din_west_data_i[ARRAY_H-1:0],
    output logic                                din_west_ready_o[ARRAY_H-1:0],

    input  logic                                din_north_valid_i[ARRAY_W-1:0],
    input  logic signed [INT_W-1:0]             din_north_data_i [ARRAY_W-1:0],
    output logic                                din_north_ready_o[ARRAY_W-1:0],

    output logic                                dout_east_valid_o[ARRAY_H-1:0],
    output logic signed [INT_W-1:0]             dout_east_data_o  [ARRAY_H-1:0],
    input  logic                                dout_east_ready_i [ARRAY_H-1:0],

    output logic                                dout_south_valid_o[ARRAY_W-1:0],
    output logic signed [INT_W-1:0]             dout_south_data_o [ARRAY_W-1:0],
    input  logic                                dout_south_ready_i[ARRAY_W-1:0],

    output logic signed[ACC_W-1:0]              drain_out_o [ARRAY_W-1:0]
);

    // ====================================================================
    // 1. Latch-based ICG
    // ====================================================================
    logic clk_en;
    logic clk_en_latch;

    // Open CLK when (!fc_mode) AND (drain stage)
    assign clk_en = (~fc_mode_i) | drain_en_i;

    always_latch begin
        if (!clk_i) begin
            clk_en_latch <= clk_en;
        end
    end

    logic clk_gated_cols;
    assign clk_gated_cols = clk_i & clk_en_latch;

    // ====================================================================
    // 2. 1D Interface and Drain-chain
    // ====================================================================
    stream_if h_inter [ARRAY_H * (ARRAY_W + 1)] ();
    stream_if v_inter [(ARRAY_H + 1) * ARRAY_W] ();

    logic signed[ACC_W-1:0] drain_chain [ARRAY_H:0][ARRAY_W-1:0];

    genvar r, c;
    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_drain_boundary
            assign drain_chain[0][c] = '0;
            assign drain_out_o[c]    = drain_chain[ARRAY_H][c];
        end

        for (r = 0; r < ARRAY_H; r++) begin : gen_h_boundary
            localparam int WEST_IDX = r * (ARRAY_W + 1) + 0;
            localparam int EAST_IDX = r * (ARRAY_W + 1) + ARRAY_W;

            assign h_inter[WEST_IDX].valid = din_west_valid_i[r];
            assign h_inter[WEST_IDX].data  = din_west_data_i[r];
            assign din_west_ready_o[r]     = h_inter[WEST_IDX].ready;

            assign dout_east_valid_o[r]    = h_inter[EAST_IDX].valid;
            assign dout_east_data_o[r]     = h_inter[EAST_IDX].data;
            assign h_inter[EAST_IDX].ready = dout_east_ready_i[r];
        end

        for (c = 0; c < ARRAY_W; c++) begin : gen_v_boundary
            localparam int NORTH_IDX = 0 * ARRAY_W + c;
            localparam int SOUTH_IDX = ARRAY_H * ARRAY_W + c;

            assign v_inter[NORTH_IDX].valid  = din_north_valid_i[c];
            assign v_inter[NORTH_IDX].data   = din_north_data_i[c];
            assign din_north_ready_o[c]      = v_inter[NORTH_IDX].ready;

            assign dout_south_valid_o[c]     = v_inter[SOUTH_IDX].valid;
            assign dout_south_data_o[c]      = v_inter[SOUTH_IDX].data;
            assign v_inter[SOUTH_IDX].ready  = dout_south_ready_i[c];
        end
    endgenerate

    generate
        for (r = 0; r < ARRAY_H; r++) begin : row_gen
            for (c = 0; c < ARRAY_W; c++) begin : col_gen

                localparam int H_IDX_IN  = r * (ARRAY_W + 1) + c;
                localparam int H_IDX_OUT = r * (ARRAY_W + 1) + c + 1;
                localparam int V_IDX_IN  = r * ARRAY_W + c;
                localparam int V_IDX_OUT = (r + 1) * ARRAY_W + c;

                if (c == 0) begin : gen_fc_pe
                    fc_pe #(
                        .INT_W(INT_W),
                        .ACC_W(ACC_W)
                    ) u_fc_pe (
                        .clk_i             (clk_i),
                        .rst_async_n_i     (rst_async_n_i),
                        .fc_mode_i         (fc_mode_i),
                        .broadcast_feature (broadcast_feature_i),
                        .preload_i         (preload_i),
                        .preload_num_i     (bias_i[r]),
                        .drain_en_i        (drain_en_i),
                        .drain_in_i        (drain_chain[r][c]),
                        .drain_out_o       (drain_chain[r+1][c]),
                        .din_west          (h_inter[H_IDX_IN].slave),
                        .dout_east         (h_inter[H_IDX_OUT].master),
                        .din_north         (v_inter[V_IDX_IN].slave),
                        .dout_south        (v_inter[V_IDX_OUT].master)
                    );
                end : gen_fc_pe
                else begin : gen_conv_pe
                    conv_pe #(
                        .INT_W(INT_W),
                        .ACC_W(ACC_W)
                    ) u_conv_pe (
                        .clk_i             (clk_gated_cols),
                        .rst_async_n_i     (rst_async_n_i),
                        .preload_i         (preload_i),
                        .preload_num_i     (bias_i[r]),
                        .drain_en_i        (drain_en_i),
                        .drain_in_i        (drain_chain[r][c]),
                        .drain_out_o       (drain_chain[r+1][c]),
                        .din_west          (h_inter[H_IDX_IN].slave),
                        .dout_east         (h_inter[H_IDX_OUT].master),
                        .din_north         (v_inter[V_IDX_IN].slave),
                        .dout_south        (v_inter[V_IDX_OUT].master)
                    );
                end : gen_conv_pe

            end : col_gen
        end : row_gen
    endgenerate
endmodule
