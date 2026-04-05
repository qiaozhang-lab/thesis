/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:29:02
 * @LastEditTime: 2026-04-05 00:55:54
 * @LastEditors: Qiao Zhang
 * @Description: Standard Processing Element for the systolic array.
 *               Features integrated MAC and handshake stream propagation.
 *               Reuses the vertical daisy-chain draining port for 0-routing-overhead serial Bias preloading.
 * @FilePath: /thesis/hardware/rtl/compute/pe/pe/conv_pe.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module conv_pe #(
    parameter int INT_W = 8,
    parameter int ACC_W = 32
)(
    input   logic                       clk_i,
    input   logic                       rst_async_n_i,

    input   logic                       preload_i,
    input   logic                       drain_en_i,
    input   logic signed [ACC_W-1:0]    drain_in_i,
    output  logic signed [ACC_W-1:0]    drain_out_o,

    stream_if.slave                     din_west,
    stream_if.master                    dout_east,
    stream_if.slave                     din_north,
    stream_if.master                    dout_south
);

    logic signed [ACC_W-1:0]   acc_val;
    logic signed [INT_W-1:0]   row_data;
    logic signed [INT_W-1:0]   col_data;
    logic                      row_valid_reg;
    logic                      col_valid_reg;

    logic signed [2*INT_W-1:0] product;
    logic                      west_fire;
    logic                      north_fire;
    logic                      fire;

    assign west_fire  = din_west.valid  && ((~row_valid_reg) || dout_east.ready);
    assign north_fire = din_north.valid && ((~col_valid_reg) || dout_south.ready);
    assign fire       = west_fire && north_fire;

    assign din_west.ready  = west_fire;
    assign din_north.ready = north_fire;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            acc_val       <= '0;
            row_data      <= '0;
            col_data      <= '0;
            row_valid_reg <= 1'b0;
            col_valid_reg <= 1'b0;
        end else begin
            // 1. Unified Accumulate / Serial Preload / Drain Priority
            if (preload_i | drain_en_i) begin
                acc_val <= drain_in_i;
            end else if (fire) begin
                acc_val <= acc_val + product;
            end

            // 2. West to East propagation
            if (west_fire) begin
                row_valid_reg <= 1'b1;
                row_data      <= din_west.data;
            end else if (dout_east.ready) begin
                row_valid_reg <= 1'b0;
            end

            // 3. North to South propagation
            if (north_fire) begin
                col_valid_reg <= 1'b1;
                col_data      <= din_north.data;
            end else if (dout_south.ready) begin
                col_valid_reg <= 1'b0;
            end
        end
    end

    assign dout_east.valid  = row_valid_reg;
    assign dout_south.valid = col_valid_reg;
    assign dout_east.data   = row_data;
    assign dout_south.data  = col_data;
    assign drain_out_o      = acc_val;

    multiplier u_multiplier(
        .multiplier_i   (din_west.data),
        .multiplicand_i (din_north.data),
        .product_o      (product)
    );

endmodule : conv_pe
