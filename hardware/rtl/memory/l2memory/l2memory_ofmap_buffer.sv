/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 17:22:09
 * @LastEditTime: 2026-04-13 11:44:35
 * @LastEditors: Qiao Zhang
 * @Description: L2 Output Feature Map (OFMap) Normalization Scratchpad.
 *
 *               --- Architectural Intent ---
 *              This module acts as a 16x16 spatial reassembly buffer. It
 *              "normalizes" the sequential data stream from the systolic
 *              array (which typically drains in reverse order) into a standard
 *              spatial block ready for pooling or DMA.
 *
 *               --- KEY FEATURES ---
 *              1. Ping-Pong (Double-Buffering): Uses Tile A and Tile B to decouple the
 *              high-speed compute "Producer" from the downstream "Consumer" (Pooling/DMA).
 *              This allows a new computation task to start while the previous result
 *              is being drained to external memory.
 *              2. Power-Aware Writing: Implements column-masking (`wb_col_mask_i`) to
 *              disable bit-line toggling in inactive banks, minimizing dynamic power.
 *              3. Timing Alignment: Provides 1-cycle read latency with registered outputs
 *              to facilitate high-frequency physical implementation.
 *
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_ofmap_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ofmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // Double-Buffering (Ping-Pong) Control
    // -------------------------------------------------------------------------
    // 0: Producer writes to Tile A / Consumer reads from Tile B
    // 1: Producer writes to Tile B / Consumer reads from Tile A
    input  logic                                ofmap_pp_sel_i,

    // Column mask for the write-back phase (1: Active, 0: Isolate)
    input  logic [L2_OFMAP_BANK-1:0]            wb_col_mask_i,

    // -------------------------------------------------------------------------
    // Producer Interface: Write-Back AGU (Active Write)
    // -------------------------------------------------------------------------
    input  logic                                agu_wb_wr_en_i,
    input  logic [L2_OFMAP_AW-1:0]              agu_wb_addr_i,
    input  logic signed [BYTE_W-1:0]            agu_wb_data_i [L2_OFMAP_BANK],

    // -------------------------------------------------------------------------
    // Consumer Interface: Pooling / Task DMA (Active Read)
    // -------------------------------------------------------------------------
    input  logic                                pool_dma_rd_en_i,
    input  logic [L2_OFMAP_AW-1:0]              pool_dma_rd_addr_i,
    output logic signed [BYTE_W-1:0]            pool_dma_rd_data_o [L2_OFMAP_BANK]
);

    // -------------------------------------------------------------------------
    // SRAM Wire Connections
    // -------------------------------------------------------------------------
    logic[L2_OFMAP_BANK-1:0]   tile_a_we, tile_b_we;
    logic signed[BYTE_W-1:0]   tile_a_dout [L2_OFMAP_BANK];
    logic signed[BYTE_W-1:0]   tile_b_dout [L2_OFMAP_BANK];

    // -------------------------------------------------------------------------
    // Producer Logic: Deterministic Write-Back
    // -------------------------------------------------------------------------
    always_comb begin : producer_write_enable
        for (int b = 0; b < L2_OFMAP_BANK; b++) begin
            // Fine-grained power optimization via operand isolation (masking)
            tile_a_we[b] = agu_wb_wr_en_i && wb_col_mask_i[b] && (ofmap_pp_sel_i == 1'b0);
            tile_b_we[b] = agu_wb_wr_en_i && wb_col_mask_i[b] && (ofmap_pp_sel_i == 1'b1);
        end
    end

    // -------------------------------------------------------------------------
    // Memory Instances
    // -------------------------------------------------------------------------
    generate
        for (genvar b = 0; b < L2_OFMAP_BANK; b++) begin : gen_ofmap_sram
            sram_1w1r #(
                .DATA_W (BYTE_W), .DEPTH (L2_OFMAP_DEPTH), .ADDR_W (L2_OFMAP_AW)
            ) u_tile_a (
                .clk_i   (clk_i),
                .we_i    (tile_a_we[b]),
                .waddr_i (agu_wb_addr_i),
                .wdata_i (agu_wb_data_i[b]),
                .raddr_i (pool_dma_rd_addr_i),
                .rdata_o (tile_a_dout[b])
            );

            sram_1w1r #(
                .DATA_W (BYTE_W), .DEPTH (L2_OFMAP_DEPTH), .ADDR_W (L2_OFMAP_AW)
            ) u_tile_b (
                .clk_i   (clk_i),
                .we_i    (tile_b_we[b]),
                .waddr_i (agu_wb_addr_i),
                .wdata_i (agu_wb_data_i[b]),
                .raddr_i (pool_dma_rd_addr_i),
                .rdata_o (tile_b_dout[b])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Consumer Logic: Synchronous Read-Out (1-Cycle Latency)
    // -------------------------------------------------------------------------
    logic signed [BYTE_W-1:0] rd_data_q [L2_OFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : consumer_read
        if (!rst_async_n_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                rd_data_q[b] <= '0;
            end
        end else if (pool_dma_rd_en_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                // Selection Crossbar: Reads the cluster not currently being written
                if (ofmap_pp_sel_i == 1'b0) begin
                    rd_data_q[b] <= tile_b_dout[b];
                end else begin
                    rd_data_q[b] <= tile_a_dout[b];
                end
            end
        end
    end

    // Direct output from the internal read data register
    assign pool_dma_rd_data_o = rd_data_q;

endmodule : l2memory_ofmap_buffer
