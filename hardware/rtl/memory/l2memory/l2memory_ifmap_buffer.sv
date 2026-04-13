/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-13 11:53:10
 * @LastEditors: Qiao Zhang
 * @Description: L2 Global Buffer for Bias values.
 *
 * - - -    ARCHITECTURAL DESIGN:   - - -
 * This module implements a high-bandwidth Ping-Pong (Double Buffering) SRAM
 * architecture. It decouples the DMA write process (data loading from DRAM)
 * from the AGU read process (data delivery to the compute engine).
 *
 * - - -    KEY FEATURES:           - - -
 * 1. Ping-Pong Decoupling: Controlled by ifmap_sel_i. While one RAM is being
 *    read by the compute logic, the other is being filled by DMA.
 * 2. Operand Isolation (Power Optimization): The `ifmap_col_mask_i` is applied
 *    to the read enable signals. This prevents unnecessary bit-line toggling
 *    in inactive memory banks, significantly reducing dynamic power consumption.
 * 3. Registered Output Stage: Features a 1-cycle read latency with registered
 *    data and valid signals to ensure high-frequency timing closure.
 * 4. Full Bandwidth DMA: DMA writes ignore the column mask to ensure the
 *    entire bank width is utilized during data loading.
 *
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_bias_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ifmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // Control & Masking
    // -------------------------------------------------------------------------
    input  logic                                ifmap_sel_i,      // 0: Compute->A / DMA->B, 1: Compute->B / DMA->A
    input  logic [L2_IFMAP_BANK-1:0]            ifmap_col_mask_i, // Column mask for read-side power isolation

    // -------------------------------------------------------------------------
    // AGU Read Interface (Consumer)
    // -------------------------------------------------------------------------
    input  logic                                agu_ifmap_rd_en_i,
    input  logic [L2_IFMAP_AW-1:0]              agu_ifmap_addr_i,
    output logic                                l2_ifmap_valid_o,
    output logic [L2_IFMAP_BANK-1:0]            l2_ifmap_we_o,   // Propagated mask for L1 write-enable
    output logic signed [BYTE_W-1:0]            l2_ifmap_data_o [L2_IFMAP_BANK],

    // -------------------------------------------------------------------------
    // DMA Write Interface (Producer)
    // -------------------------------------------------------------------------
    input  logic                                dma_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wdata_i [L2_IFMAP_BANK]
);

    // SRAM Model Arrays Wires
    logic signed [BYTE_W-1:0] ram_a_dout_wire [L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_dout_wire [L2_IFMAP_BANK];

    // Internal Signal Routing (Bank A/B muxed paths)
    logic [L2_IFMAP_BANK-1:0] ram_a_we,    ram_b_we;
    logic [L2_IFMAP_BANK-1:0] ram_a_re,    ram_b_re;
    logic [L2_IFMAP_AW-1:0]   ram_a_waddr, ram_b_waddr;
    logic [L2_IFMAP_AW-1:0]   ram_a_raddr, ram_b_raddr;
    logic signed [BYTE_W-1:0] ram_a_din   [L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_din   [L2_IFMAP_BANK];

    // -------------------------------------------------------------------------
    // Ping-Pong Muxing Logic
    // -------------------------------------------------------------------------
    always_comb begin : ping_pong_mux
        if (ifmap_sel_i == 1'b0) begin
            // sel=0: Compute engine reads RAM A (Masked); DMA writes RAM B (Full bandwidth)
            ram_a_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_a_raddr = agu_ifmap_addr_i;
            ram_a_we    = '0;
            ram_a_waddr = '0;
            ram_a_din   = '{default: '0};

            ram_b_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0;
            ram_b_waddr = dma_addr_i;
            ram_b_din   = dma_wdata_i;
            ram_b_re    = '0;
            ram_b_raddr = '0;
        end else begin
            // sel=1: Compute engine reads RAM B (Masked); DMA writes RAM A (Full bandwidth)
            ram_b_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_b_raddr = agu_ifmap_addr_i;
            ram_b_we    = '0;
            ram_b_waddr = '0;
            ram_b_din   = '{default: '0};

            ram_a_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0;
            ram_a_waddr = dma_addr_i;
            ram_a_din   = dma_wdata_i;
            ram_a_re    = '0;
            ram_a_raddr = '0;
        end
    end

    // -------------------------------------------------------------------------
    // Memory Instance Generation
    // -------------------------------------------------------------------------
    generate
        for (genvar b = 0; b < L2_IFMAP_BANK; b++) begin : gen_physical_banks

            // Instance Bank A
            sram_1w1r #(
                .DATA_W (BYTE_W),
                .DEPTH  (L2_IFMAP_DEPTH),
                .ADDR_W (L2_IFMAP_AW)
            ) u_ram_a (
                .clk_i   (clk_i),
                .we_i    (ram_a_we[b]),
                .waddr_i (ram_a_waddr),
                .wdata_i (ram_a_din[b]),
                .raddr_i (ram_a_raddr),
                .rdata_o (ram_a_dout_wire[b])
            );

            // Instance Bank B
            sram_1w1r #(
                .DATA_W (BYTE_W),
                .DEPTH  (L2_IFMAP_DEPTH),
                .ADDR_W (L2_IFMAP_AW)
            ) u_ram_b (
                .clk_i   (clk_i),
                .we_i    (ram_b_we[b]),
                .waddr_i (ram_b_waddr),
                .wdata_i (ram_b_din[b]),
                .raddr_i (ram_b_raddr),
                .rdata_o (ram_b_dout_wire[b])
            );
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Registered Output Stage (1-Cycle Latency)
    // -------------------------------------------------------------------------
    logic sel_q;
    logic [L2_IFMAP_BANK-1:0] mask_q;
    logic signed [BYTE_W-1:0] ram_a_dout_q [L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_dout_q [L2_IFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : output_registers
        if (!rst_async_n_i) begin
            l2_ifmap_valid_o <= 1'b0;
            sel_q            <= 1'b0;
            mask_q           <= '0;
            for (int b = 0; b < L2_IFMAP_BANK; b++) begin
                ram_a_dout_q[b] <= '0;
                ram_b_dout_q[b] <= '0;
            end
        end else begin
            l2_ifmap_valid_o <= agu_ifmap_rd_en_i;
            sel_q            <= ifmap_sel_i;
            mask_q           <= ifmap_col_mask_i; // Latch mask for operand isolation at the output

            for (int b = 0; b < L2_IFMAP_BANK; b++) begin
                // Read enable logic ensures power isolation at the bank level
                if (ram_a_re[b]) ram_a_dout_q[b] <= ram_a_dout_wire[b];
                if (ram_b_re[b]) ram_b_dout_q[b] <= ram_b_dout_wire[b];
            end
        end
    end

    // Final Muxing for data selection
    assign l2_ifmap_we_o   = mask_q;
    assign l2_ifmap_data_o = (sel_q == 1'b0) ? ram_a_dout_q : ram_b_dout_q;

endmodule : l2memory_ifmap_buffer
