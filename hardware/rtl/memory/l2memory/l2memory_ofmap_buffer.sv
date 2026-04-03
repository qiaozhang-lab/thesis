/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 17:22:09
 * @LastEditTime: 2026-04-01 10:11:19
 * @LastEditors: Qiao Zhang
 * @Description: L2 Output Feature Map (OFMap) Normalization Scratchpad.
 *
 *               --- Architectural Intent ---
 *               This module serves as a 16x16 tile-sized temporary buffer.
 *               Its primary function is to "normalize" the output of the
 *               systolic array. While the array drains data in a specific
 *               reverse-sequential order (Row 15 -> Row 0), this buffer
 *               re-assembles the data into a standard 16x16 spatial block
 *               ready for downstream consumption (e.g., Max Pooling or DMA
 *               Store to DRAM).
 *
 *               --- Double-Buffering (Ping-Pong) Architecture ---
 *               To prevent the "drain" phase from stalling the next compute
 *               task, this module implements a Ping-Pong scheme (Tile A and
 *               Tile B). One cluster is assigned to the "Producer" (WB AGU)
 *               to capture the current result, while the other is assigned
 *               to the "Consumer" (Pooling/DMA) to export the previous result.
 *
 *               --- Capacity Details ---
 *               - Configuration: 16 Banks x 16 Words.
 *               - Total Capacity: 256 bytes per cluster (Fits exactly one 16x16 tile).
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_ofmap_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ofmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // ====================================================================
    // 1. Cluster Routing Control (From CSU Register File)
    // ====================================================================
    // Selection Bit:
    // 0: Producer writes to Tile A / Consumer reads from Tile B
    // 1: Producer writes to Tile B / Consumer reads from Tile A
    input  logic                                ofmap_pp_sel_i,

    // Per-channel column mask for the write-back phase (1: Active, 0: Isolate)
    input  logic [L2_OFMAP_BANK-1:0]            wb_col_mask_i,

    // ====================================================================
    // 2. Producer Interface: Write-Back AGU (Active Write)
    // ====================================================================
    // Synchronous write enable from the WB AGU
    input  logic                                agu_wb_wr_en_i,
    // 4-bit depth address (0-15) mapping to a specific row in the tile
    input  logic [L2_OFMAP_AW-1:0]              agu_wb_addr_i,
    // Parallel row vector data (16 x 8-bit)
    input  logic signed [BYTE_W-1:0]            agu_wb_data_i [L2_OFMAP_BANK],

    // ====================================================================
    // 3. Consumer Interface: Pooling / Task DMA (Active Read)
    // ====================================================================
    // Read enable from the downstream consumer (DMA or Pooling Unit)
    input  logic                                pool_dma_rd_en_i,
    // Row address for reading (0-15)
    input  logic [L2_OFMAP_AW-1:0]              pool_dma_rd_addr_i,
    // Parallel row vector data output with 1-cycle latency
    output logic signed [BYTE_W-1:0]            pool_dma_rd_data_o [L2_OFMAP_BANK]
);

    // ====================================================================
    // A. Physical Storage (Dual 16x16 Ping-Pong Clusters)
    // ====================================================================
    // Dimensions: [Bank_Index] [Word_Address]
    // Inferred as Single-Port or Pseudo-Dual Port SRAMs during synthesis.
    logic signed [BYTE_W-1:0] tile_a [L2_OFMAP_BANK][L2_OFMAP_DEPTH];
    logic signed [BYTE_W-1:0] tile_b [L2_OFMAP_BANK][L2_OFMAP_DEPTH];

    // ====================================================================
    // B. Producer Logic: Deterministic Write-Back
    // ====================================================================
    always_ff @(posedge clk_i) begin
        if (agu_wb_wr_en_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                // Fine-grained power optimization: Only flip bit-lines for active columns
                if (wb_col_mask_i[b]) begin
                    if (ofmap_pp_sel_i == 1'b0) begin
                        tile_a[b][agu_wb_addr_i] <= agu_wb_data_i[b];
                    end else begin
                        tile_b[b][agu_wb_addr_i] <= agu_wb_data_i[b];
                    end
                end
            end
        end
    end

    // ====================================================================
    // C. Consumer Logic: Synchronous Read-Out
    // ====================================================================
    // Registered read buffer to model 1-cycle SRAM access latency
    logic signed [BYTE_W-1:0] rd_data_q [L2_OFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                rd_data_q[b] <= '0;
            end
        end else if (pool_dma_rd_en_i) begin
            for (int b = 0; b < L2_OFMAP_BANK; b++) begin
                // Crossbar: If Producer is writing Tile A, Consumer reads from Tile B.
                // This ensures data isolation between the compute core and the bus.
                if (ofmap_pp_sel_i == 1'b0) begin
                    rd_data_q[b] <= tile_b[b][pool_dma_rd_addr_i];
                end else begin
                    rd_data_q[b] <= tile_a[b][pool_dma_rd_addr_i];
                end
            end
        end
    end

    // Direct output from the read-access register
    assign pool_dma_rd_data_o = rd_data_q;

endmodule : l2memory_ofmap_buffer
