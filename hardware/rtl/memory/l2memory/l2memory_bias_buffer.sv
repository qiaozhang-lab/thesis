/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-13 11:44:02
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

    // -------------------------------------------------------------------------
    // SRAM Wire Connections
    // -------------------------------------------------------------------------
    logic [L2_BIAS_BANK-1:0]    ping_we, pong_we;
    logic signed [WORD_W-1:0]   ping_dout [L2_BIAS_BANK];
    logic signed [WORD_W-1:0]   pong_dout[L2_BIAS_BANK];

    // -------------------------------------------------------------------------
    // Memory Write Logic (DMA Side)
    // -------------------------------------------------------------------------
    always_comb begin : write_enable_logic
        for (int b = 0; b < L2_BIAS_BANK; b++) begin
            // Write to Pong when AGU uses Ping (sel=0)
            pong_we[b] = l2_bias_wr_en_i && (l2_bias_wr_bank_i == (L2_BIAS_BANK_AW)'(b)) && (bias_bank_sel_i == 1'b0);
            // Write to Ping when AGU uses Pong (sel=1)
            ping_we[b] = l2_bias_wr_en_i && (l2_bias_wr_bank_i == (L2_BIAS_BANK_AW)'(b)) && (bias_bank_sel_i == 1'b1);
        end
    end

    // -------------------------------------------------------------------------
    // Memory Instances
    // -------------------------------------------------------------------------
    generate
        for (genvar b = 0; b < L2_BIAS_BANK; b++) begin : gen_bias_sram
            sram_1w1r #(
                .DATA_W (WORD_W), .DEPTH (L2_BIAS_DEPTH), .ADDR_W (L2_BIAS_AW)
            ) u_ping_ram (
                .clk_i   (clk_i),
                .we_i    (ping_we[b]),
                .waddr_i (l2_bias_wr_addr_i),
                .wdata_i (l2_bias_wr_data_i),
                .raddr_i (agu_bias_rd_addr_i),
                .rdata_o (ping_dout[b])
            );

            sram_1w1r #(
                .DATA_W (WORD_W), .DEPTH (L2_BIAS_DEPTH), .ADDR_W (L2_BIAS_AW)
            ) u_pong_ram (
                .clk_i   (clk_i),
                .we_i    (pong_we[b]),
                .waddr_i (l2_bias_wr_addr_i),
                .wdata_i (l2_bias_wr_data_i),
                .raddr_i (agu_bias_rd_addr_i),
                .rdata_o (pong_dout[b])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Memory Read Logic (AGU Side) - Asynchronous Read-out
    // -------------------------------------------------------------------------
    always_comb begin : agu_vector_read
        for (int j = 0; j < L2_BIAS_BANK; j++) begin
            if (bias_bank_sel_i == 1'b0) begin
                l2_bias_data_vec_o[j] = ping_dout[j];
            end else begin
                l2_bias_data_vec_o[j] = pong_dout[j];
            end
        end
    end

endmodule : l2memory_bias_buffer
