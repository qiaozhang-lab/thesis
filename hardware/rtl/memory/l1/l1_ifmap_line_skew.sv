/**
 * Author: Qiao Zhang
 * Date: 2026-03-22
 * Description: L1 IFMap Line Buffer & Skewing Engine.
 *              - Incorporates 2D FIFO with "Shift-Left & Drop" semantics for sliding window.
 *              - Incorporates Skew FIFOs to convert dense row into skewed wavefront.
 *              - FC mode broadcast bypass.
 * @FilePath: /thesis/hardware/rtl/memory/l1/l1_ifmap_line_skew.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1_ifmap_line_skew #(
    parameter int FIFO_DEPTH = 4
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        fc_mode_i,
    input  logic signed [INT_W-1:0]     broadcast_feature_i,

    input  logic                        l2_valid_i,
    input  logic [BANK_NUM_W*INT_W-1:0] l2_data_i,
    input  logic                        drop_en_i,
    input  logic                        shift_left_en_i,
    input  logic signed [INT_W-1:0]     halo_pixel_i,
    input  logic                        skew_en_i,

    output logic                        ifmap_valid_o [BANK_NUM_W-1:0],
    output logic signed [INT_W-1:0]     ifmap_data_o [BANK_NUM_W-1:0]
);

    logic signed [INT_W-1:0] head_row [BANK_NUM_W-1:0];
    logic head_valid;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            head_valid <= 1'b0;
            for (int c = 0; c < BANK_NUM_W; c++) begin
                head_row[c] <= '0;
            end
        end else if (fc_mode_i) begin
            head_valid <= 1'b0;
            for (int c = 0; c < BANK_NUM_W; c++) begin
                head_row[c] <= '0;
            end
        end else begin
            if (l2_valid_i && drop_en_i) begin
                for (int c = 0; c < BANK_NUM_W; c++) begin
                    head_row[c] <= l2_data_i[c*INT_W +: INT_W];
                end
                head_valid <= 1'b1;
            end else if (l2_valid_i && shift_left_en_i) begin
                for (int c = 0; c < BANK_NUM_W-1; c++) begin
                    head_row[c] <= head_row[c+1];
                end
                head_row[BANK_NUM_W-1] <= halo_pixel_i;
                head_valid <= 1'b1;
            end else begin
                head_valid <= 1'b0;
            end
        end
    end

    genvar j;
    generate
        for (j = 0; j < BANK_NUM_W; j++) begin : gen_ifmap_skew_lanes
            if (j == 0) begin : gen_col_0
                assign ifmap_valid_o[0] = fc_mode_i ? l2_valid_i : head_valid;
                assign ifmap_data_o[0]  = fc_mode_i ? broadcast_feature_i : head_row[0];
            end else begin : gen_col_delayed
                logic [INT_W-1:0] sr_data [j-1:0];
                logic             sr_valid [j-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < j; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i) begin
                        for (int k = 0; k < j; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i && l2_valid_i) begin
                        sr_data[0]  <= head_row[j];
                        sr_valid[0] <= head_valid;
                        for (int k = 1; k < j; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end else if (!l2_valid_i) begin
                        for (int k = 0; k < j; k++) begin
                            sr_valid[k] <= 1'b0;
                        end
                    end
                end

                assign ifmap_valid_o[j] = fc_mode_i ? l2_valid_i : sr_valid[j-1];
                assign ifmap_data_o[j]  = fc_mode_i ? broadcast_feature_i : sr_data[j-1];
            end
        end
    endgenerate

endmodule : l1_ifmap_line_skew
