/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-16 21:59:55
 * @LastEditTime: 2026-03-22 21:20:03
 * @LastEditors: Qiao Zhang
 * @Description: L2 IO Feature Buffer (Unified IFMap & OFMap).
 *               - Supports Tile-level Ping-Pong overlap (Intra-layer).
 *               - Supports Memory Cluster Swapping (Inter-layer reuse).
 *               - Spilling control via DMA OFMap read interface.
 * @FilePath: /thesis/hardware/rtl/memory/l2/l2_io_feature_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l2_io_feature_buffer (
    input  logic clk_i,

    // ==========================================
    // 1. Layer-level & Tile-level Control
    // ==========================================
    // 0: MEM_X is IFMap, MEM_Y is OFMap.
    // 1: MEM_Y is IFMap, MEM_X is OFMap (Next Layer Reuse)
    input  logic layer_swap_i,

    // Intra-layer tile overlapping
    input  logic ifmap_ping_active_i,
    input  logic ofmap_ping_active_i,

    // Software controlled DRAM spilling
    input  logic spill_en_i,

    // ==========================================
    // 2. IFMap Interfaces
    // ==========================================
    input  logic                        dma_ifmap_we_i,
    input  logic [L2_IFMAP_AW-1:0]      dma_ifmap_addr_i,
    input  logic [BANK_NUM_W*INT_W-1:0] dma_ifmap_wdata_i,

    input  logic                        l1_ifmap_re_i,
    input  logic [L2_IFMAP_AW-1:0]      l1_ifmap_addr_i,
    output logic [BANK_NUM_W*INT_W-1:0] l1_ifmap_rdata_o,

    // ==========================================
    // 3. OFMap Interfaces
    // ==========================================
    input  logic                        l1_ofmap_we_i,
    input  logic [L2_OFMAP_AW-1:0]      l1_ofmap_addr_i,
    input  logic [BANK_NUM_W*INT_W-1:0] l1_ofmap_wdata_i,

    input  logic                        dma_ofmap_re_i,
    input  logic [L2_OFMAP_AW-1:0]      dma_ofmap_addr_i,
    output logic [BANK_NUM_W*INT_W-1:0] dma_ofmap_rdata_o
);

    genvar b;
    generate
        for (b = 0; b < BANK_NUM_W; b++) begin : gen_io_bank

            // Physical Memory Clusters (X and Y), each has Ping/Pong for Tiling
            logic [INT_W-1:0] mem_x_ping [0:L2_IFMAP_DEPTH-1];
            logic [INT_W-1:0] mem_x_pong [0:L2_IFMAP_DEPTH-1];

            logic [INT_W-1:0] mem_y_ping [0:L2_IFMAP_DEPTH-1];
            logic [INT_W-1:0] mem_y_pong [0:L2_IFMAP_DEPTH-1];

            wire [INT_W-1:0]  dma_ifmap_wdata_slice = dma_ifmap_wdata_i[b*INT_W +: INT_W];
            wire [INT_W-1:0]  l1_ofmap_wdata_slice  = l1_ofmap_wdata_i[b*INT_W +: INT_W];

            // -------------------------------------------------------------
            // WRITE ROUTING
            // -------------------------------------------------------------
            always_ff @(posedge clk_i) begin
                if (layer_swap_i == 1'b0) begin
                    // State 0: IFMap writes to X, OFMap writes to Y
                    if (dma_ifmap_we_i) begin
                        if (ifmap_ping_active_i) mem_x_pong[dma_ifmap_addr_i] <= dma_ifmap_wdata_slice;
                        else                     mem_x_ping[dma_ifmap_addr_i] <= dma_ifmap_wdata_slice;
                    end
                    if (l1_ofmap_we_i) begin
                        if (ofmap_ping_active_i) mem_y_ping[l1_ofmap_addr_i] <= l1_ofmap_wdata_slice;
                        else                     mem_y_pong[l1_ofmap_addr_i] <= l1_ofmap_wdata_slice;
                    end
                end else begin
                    // State 1: IFMap writes to Y, OFMap writes to X (Layer Swapped)
                    if (dma_ifmap_we_i) begin
                        if (ifmap_ping_active_i) mem_y_pong[dma_ifmap_addr_i] <= dma_ifmap_wdata_slice;
                        else                     mem_y_ping[dma_ifmap_addr_i] <= dma_ifmap_wdata_slice;
                    end
                    if (l1_ofmap_we_i) begin
                        if (ofmap_ping_active_i) mem_x_ping[l1_ofmap_addr_i] <= l1_ofmap_wdata_slice;
                        else                     mem_x_pong[l1_ofmap_addr_i] <= l1_ofmap_wdata_slice;
                    end
                end
            end

            // -------------------------------------------------------------
            // READ ROUTING
            // -------------------------------------------------------------
            always_ff @(posedge clk_i) begin
                if (layer_swap_i == 1'b0) begin
                    // State 0: IFMap reads from X, OFMap reads from Y
                    if (l1_ifmap_re_i) begin
                        if (ifmap_ping_active_i) l1_ifmap_rdata_o[b*INT_W +: INT_W] <= mem_x_ping[l1_ifmap_addr_i];
                        else                     l1_ifmap_rdata_o[b*INT_W +: INT_W] <= mem_x_pong[l1_ifmap_addr_i];
                    end
                    // Only read OFMap to DRAM if spilling is explicitly enabled
                    if (spill_en_i && dma_ofmap_re_i) begin
                        if (ofmap_ping_active_i) dma_ofmap_rdata_o[b*INT_W +: INT_W] <= mem_y_pong[dma_ofmap_addr_i];
                        else                     dma_ofmap_rdata_o[b*INT_W +: INT_W] <= mem_y_ping[dma_ofmap_addr_i];
                    end else begin
                        dma_ofmap_rdata_o[b*INT_W +: INT_W] <= '0;
                    end
                end else begin
                    // State 1: IFMap reads from Y, OFMap reads from X
                    if (l1_ifmap_re_i) begin
                        if (ifmap_ping_active_i) l1_ifmap_rdata_o[b*INT_W +: INT_W] <= mem_y_ping[l1_ifmap_addr_i];
                        else                     l1_ifmap_rdata_o[b*INT_W +: INT_W] <= mem_y_pong[l1_ifmap_addr_i];
                    end
                    if (spill_en_i && dma_ofmap_re_i) begin
                        if (ofmap_ping_active_i) dma_ofmap_rdata_o[b*INT_W +: INT_W] <= mem_x_pong[dma_ofmap_addr_i];
                        else                     dma_ofmap_rdata_o[b*INT_W +: INT_W] <= mem_x_ping[dma_ofmap_addr_i];
                    end else begin
                        dma_ofmap_rdata_o[b*INT_W +: INT_W] <= '0;
                    end
                end
            end

        end
    endgenerate
endmodule : l2_io_feature_buffer
