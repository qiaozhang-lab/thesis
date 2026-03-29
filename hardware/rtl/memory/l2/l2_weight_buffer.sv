/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-16 21:56:50
 * @LastEditTime: 2026-03-22 21:28:56
 * @LastEditors: Qiao Zhang
 * @Description: L2 Weight Buffer (16 Banks x 8-bit).
 *               Supports DMA Write (Pong) and L1 Read (Ping) overlap.
 * @FilePath: /thesis/hardware/rtl/memory/l2/l2_weight_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l2_weight_buffer (
    input  logic                        clk_i,

    input  logic                        ping_active_i,

    // DMA Write Interface
    input  logic                        dma_we_i,
    input  logic[L2_WEIGHT_AW-1:0]      dma_addr_i,
    input  logic[BANK_NUM_H*INT_W-1:0]  dma_wdata_i, // 128-bit

    // L1 Read Interface
    input  logic                        l1_re_i,
    input  logic [L2_WEIGHT_AW-1:0]     l1_addr_i,
    output logic [BANK_NUM_H*INT_W-1:0] l1_rdata_o   // 128-bit
);

    genvar b;
    generate
        for (b = 0; b < BANK_NUM_H; b++) begin : gen_weight_bank
            logic [INT_W-1:0] rams_ping [0:L2_WEIGHT_DEPTH-1];
            logic [INT_W-1:0] rams_pong[0:L2_WEIGHT_DEPTH-1];

            wire [INT_W-1:0] dma_wdata_slice = dma_wdata_i[b*INT_W +: INT_W];

            always_ff @(posedge clk_i) begin
                if (dma_we_i) begin
                    if (ping_active_i) rams_pong[dma_addr_i] <= dma_wdata_slice;
                    else               rams_ping[dma_addr_i] <= dma_wdata_slice;
                end

                if (l1_re_i) begin
                    if (ping_active_i) l1_rdata_o[b*INT_W +: INT_W] <= rams_ping[l1_addr_i];
                    else               l1_rdata_o[b*INT_W +: INT_W] <= rams_pong[l1_addr_i];
                end
            end
        end
    endgenerate
endmodule : l2_weight_buffer
