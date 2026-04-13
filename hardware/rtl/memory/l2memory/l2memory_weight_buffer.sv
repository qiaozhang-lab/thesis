/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 15:24:10
 * @LastEditTime: 2026-04-13 11:45:35
 * @LastEditors: Qiao Zhang
 * @Description: L2 Global Weight Buffer with Ping-Pong Architecture.
 *
 * - - -    ARCHITECTURAL DESIGN:   - - -
 * This module implements a Double-Buffering (Ping-Pong) scheme for weight storage.
 * It is designed to sustain high compute throughput by allowing the DMA engine
 * to load the next set of weights into one RAM cluster while the Address
 * Generation Unit (AGU) streams current weights to the systolic array from
 * the other cluster.
 *
 * - - -    KEY FEATURES:           - - -
 * 1. Ping-Pong Decoupling: Controlled by `pingpong_sel_i`. When the selector
 *    is high, DMA targets the Ping RAM while AGU reads from the Pong RAM.
 * 2. Robust State Handling: Explicit logic handles potential X-state issues
 *    during simulation to ensure deterministic hardware behavior.
 * 3. Operand Isolation (Row Masking): The `row_mask_i` is used to gate the
 *    weight delivery. Rows not required for the current calculation are
 *    strictly zeroed out to minimize switching activity in the compute core.
 * 4. Synchronous Read Path: Features a registered output for data, valid,
 *    and write-enable signals to ensure timing closure at high frequencies.
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_weight_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_weight_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // Control & Masking
    // -------------------------------------------------------------------------
    input  logic                                pingpong_sel_i, // 1: DMA->Ping/AGU->Pong, 0: DMA->Pong/AGU->Ping
    input  logic [L2_WEIGHT_BANK-1:0]           row_mask_i,     // Active row mask for compute-side isolation

    // -------------------------------------------------------------------------
    // DMA Write Interface (Producer)
    // -------------------------------------------------------------------------
    input  logic                                dma_wgt_valid_i,
    input  logic [L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_data_i [L2_WEIGHT_BANK],

    // -------------------------------------------------------------------------
    // AGU Read Interface (Consumer)
    // -------------------------------------------------------------------------
    input  logic                                agu_wgt_rd_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             agu_wgt_addr_i,

    output logic                                l2_weight_valid_o,
    output logic [L2_WEIGHT_BANK-1:0]           l2_weight_we_o,  // Mask propagated to L1
    output logic signed [BYTE_W-1:0]            l2_weight_data_o [L2_WEIGHT_BANK]
);

    // -------------------------------------------------------------------------
    // SRAM Wire Connections
    // -------------------------------------------------------------------------
    logic [L2_WEIGHT_BANK-1:0]  ping_we, pong_we;
    logic signed [BYTE_W-1:0]   ping_dout [L2_WEIGHT_BANK];
    logic signed [BYTE_W-1:0]   pong_dout [L2_WEIGHT_BANK];

    // -------------------------------------------------------------------------
    // PART 1: Write Path Logic (DMA Loading)
    // -------------------------------------------------------------------------
    always_comb begin : write_enable_logic
        for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
            ping_we[b] = dma_wgt_valid_i && (pingpong_sel_i == 1'b1);
            // Default to Pong in case of X or 0 (matches original simulation behavior)
            pong_we[b] = dma_wgt_valid_i && (pingpong_sel_i != 1'b1);
        end
    end

    // -------------------------------------------------------------------------
    // Memory Instances
    // -------------------------------------------------------------------------
    generate
        for (genvar b = 0; b < L2_WEIGHT_BANK; b++) begin : gen_weight_sram
            sram_1w1r #(
                .DATA_W (BYTE_W), .DEPTH (L2_WEIGHT_DEPTH), .ADDR_W (L2_WEIGHT_AW)
            ) u_ping_ram (
                .clk_i   (clk_i),
                .we_i    (ping_we[b]),
                .waddr_i (dma_wgt_addr_i),
                .wdata_i (dma_wgt_data_i[b]),
                .raddr_i (agu_wgt_addr_i),
                .rdata_o (ping_dout[b])
            );

            sram_1w1r #(
                .DATA_W (BYTE_W), .DEPTH (L2_WEIGHT_DEPTH), .ADDR_W (L2_WEIGHT_AW)
            ) u_pong_ram (
                .clk_i   (clk_i),
                .we_i    (pong_we[b]),
                .waddr_i (dma_wgt_addr_i),
                .wdata_i (dma_wgt_data_i[b]),
                .raddr_i (agu_wgt_addr_i),
                .rdata_o (pong_dout[b])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // PART 2: Read Path Logic (AGU Compute Streaming)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : read_logic
        if (!rst_async_n_i) begin
            l2_weight_valid_o <= 1'b0;
            l2_weight_we_o    <= '0;
            for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                l2_weight_data_o[b] <= '0;
            end
        end else begin
            l2_weight_valid_o <= agu_wgt_rd_en_i;

            if (agu_wgt_rd_en_i) begin
                l2_weight_we_o <= row_mask_i;
                for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                    // Row-level power isolation
                    if (row_mask_i[b]) begin
                        if (pingpong_sel_i == 1'b1)
                            l2_weight_data_o[b] <= pong_dout[b];
                        else
                            l2_weight_data_o[b] <= ping_dout[b];
                    end else begin
                        l2_weight_data_o[b] <= '0;
                    end
                end
            end else begin
                l2_weight_we_o <= '0;
            end
        end
    end

endmodule : l2memory_weight_buffer
