/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-18 19:56:40
 * @LastEditTime: 2026-03-23 11:38:12
 * @LastEditors: Qiao Zhang
 * @Description: L1 Weight Skew Buffer
 *              Skews weight vectors into a diagonal wavefront.
 *              Includes a phase-alignment register to match IFMap Line Buffer latency.
 * @FilePath: /thesis/hardware/rtl/memory/l1/l1_weight_skew.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1_weight_skew (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,
    input  logic                        fc_mode_i,
    input  logic                        skew_en_i,
    input  logic                        l2_valid_i,
    input  logic [BANK_NUM_H*INT_W-1:0] l2_data_i,
    output logic                        weight_valid_o [BANK_NUM_H-1:0],
    output logic signed [INT_W-1:0]     weight_data_o [BANK_NUM_H-1:0]
);

    logic                        head_valid;
    logic [BANK_NUM_H*INT_W-1:0]  head_data;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            head_valid <= 1'b0;
            head_data  <= '0;
        end else if (fc_mode_i) begin
            head_valid <= 1'b0;
            head_data  <= '0;
        end else if (skew_en_i && l2_valid_i) begin
            head_valid <= 1'b1;
            head_data  <= l2_data_i;
        end else if (!l2_valid_i) begin
            head_valid <= 1'b0;
        end
    end

    genvar i;
    generate
        for (i = 0; i < BANK_NUM_H; i++) begin : gen_weight_skew_lanes
            wire signed [INT_W-1:0] fc_slice;
            wire signed [INT_W-1:0] conv_slice;

            assign fc_slice   = l2_data_i[i*INT_W +: INT_W];
            assign conv_slice = head_data[i*INT_W +: INT_W];

            if (i == 0) begin : gen_row_0
                assign weight_valid_o[0] = fc_mode_i ? l2_valid_i : head_valid;
                assign weight_data_o[0]  = fc_mode_i ? fc_slice : conv_slice;
            end else begin : gen_row_delayed
                logic [INT_W-1:0] sr_data [i-1:0];
                logic             sr_valid [i-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i && l2_valid_i) begin
                        sr_data[0]  <= conv_slice;
                        sr_valid[0] <= head_valid;
                        for (int k = 1; k < i; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end else if (!l2_valid_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_valid[k] <= 1'b0;
                        end
                    end
                end

                assign weight_valid_o[i] = fc_mode_i ? l2_valid_i : sr_valid[i-1];
                assign weight_data_o[i]  = fc_mode_i ? fc_slice   : sr_data[i-1];
            end
        end
    endgenerate

endmodule : l1_weight_skew
