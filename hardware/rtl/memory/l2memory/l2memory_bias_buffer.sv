/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-05 16:10:24
 * @LastEditors: Qiao Zhang
 * @Description: L2 Global Buffer for Bias values.
 *
 * - - -    ARCHITECTURAL DESIGN:   - - -
 * Implements a Ping-Pong (Double Buffering) memory scheme to facilitate
 * simultaneous data movement. While the DMA engine writes new bias values
 * into one bank, the Address Generation Unit (AGU) can read established
 * data from the other bank without structural hazards or pipeline stalls.
 *
 * - - -    KEY FEATURES:           - - -
 * 1. Ping-Pong Buffering: Controlled by bias_bank_sel_i to toggle between
 *    active compute data and background DMA transfers.
 * 2. Independent DMA Port: Supports targeted bank/address writing for
 *    external memory-to-SRAM transfers.
 * 3. Parallel AGU Vector Read: Provides the entire bias row (vector) to the
 *    compute engine in a single cycle based on the provided address.
 *
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_bias_buffer.sv
 */


`timescale 1ns/1ps
`include "def_memory.sv"
`include "def_basic.sv"

module l2memory_bias_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Bank Selection Control
    // 0: AGU reads from Ping / DMA writes to Pong
    // 1: AGU reads from Pong / DMA writes to Ping
    input  logic                        bias_bank_sel_i,

    // -------------------------------------------------------------------------
    // DMA Write Port: Independent access for external data loading
    // -------------------------------------------------------------------------
    input  logic                        l2_bias_wr_en_i,   // Master write enable
    input  logic [L2_BIAS_BANK_AW-1:0]  l2_bias_wr_bank_i, // Target bank index
    input  logic [L2_BIAS_AW-1:0]       l2_bias_wr_addr_i, // Address within the bank
    input  logic signed [WORD_W-1:0]    l2_bias_wr_data_i, // Bias data payload

    // -------------------------------------------------------------------------
    // AGU Read Port: Parallel vector access for compute logic
    // -------------------------------------------------------------------------
    input  logic                        agu_bias_rd_en_i,   // Read request from AGU
    input  logic [L2_BIAS_AW-1:0]       agu_bias_rd_addr_i, // Shared address for all banks
    output logic signed [WORD_W-1:0]    l2_bias_data_vec_o [L2_BIAS_BANK]
);

    // Memory Clusters (Ping and Pong banks)
    logic signed [WORD_W-1:0] ping_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];
    logic signed [WORD_W-1:0] pong_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];

    // -------------------------------------------------------------------------
    // Memory Write Logic (DMA Side)
    // -------------------------------------------------------------------------
    genvar b;
    generate
        for (b = 0; b < L2_BIAS_BANK; b++) begin : gen_bias_write
            always_ff @(posedge clk_i) begin
                // Check if the current bank 'b' is being targeted by DMA
                if (l2_bias_wr_en_i && (l2_bias_wr_bank_i == (L2_BIAS_BANK_AW)'(b))) begin
                    if (bias_bank_sel_i == 1'b0) begin
                        // DMA writes to Pong when AGU is using Ping
                        pong_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end else begin
                        // DMA writes to Ping when AGU is using Pong
                        ping_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end
                end
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Memory Read Logic (AGU Side)
    // -------------------------------------------------------------------------
    // Asynchronous read-out to provide immediate vector data to the compute core.
    always_comb begin : agu_vector_read
        for (int j = 0; j < L2_BIAS_BANK; j++) begin
            if (bias_bank_sel_i == 1'b0) begin
                l2_bias_data_vec_o[j] = ping_ram[j][agu_bias_rd_addr_i];
            end else begin
                l2_bias_data_vec_o[j] = pong_ram[j][agu_bias_rd_addr_i];
            end
        end
    end

endmodule : l2memory_bias_buffer
