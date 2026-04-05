/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-23 19:25:21
 * @LastEditTime: 2026-04-04 23:25:51
 * @LastEditors: Qiao Zhang
 * @Description: L1 Bias Buffer (Masked Prefetch Vector FIFO).
 *               - Implements a First-Word Fall-Through (FWFT) FIFO to provide zero-latency data for the Compute Top.
 *               - Uses unified pointers to maintain spatial synchronization across all 16 channels (BANK_NUM_H).
 *               - Supports per-channel Write Masking (l2_bias_we_i) to handle layers with fewer than 16 output channels.
 *               - Supports per-channel Output Masking (preload_mask_i) for Operand Isolation, preventing unnecessary power consumption in the array.
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_bias_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l1memory_bias_buffer (
    input  logic                          clk_i,
    input  logic                          rst_async_n_i,

    // ============================================================
    // 1. L2 Write Interface (Push from L2 Memory / DMA)
    // ============================================================
    // Global write enable from CSU
    input  logic                          l2_bias_valid_i,
    // Per-channel write mask (16-bit)
    input  logic [L1_BIAS_WIDTH-1:0]      l2_bias_we_i,
    // Dense bias vector input (16 x 32-bit)
    input  logic signed [WORD_W-1:0]      l2_bias_data_i [L1_BIAS_WIDTH],

    // FIFO Status Flags for CSU Flow Control
    output logic                          l1_bias_full_o,
    output logic                          l1_bias_empty_o,

    // ============================================================
    // 2. Compute Top Interface (Pop / Read)
    // ============================================================
    // Global pop trigger (connected to compute_top.preload_i)
    input  logic                          preload_pulse_i,
    // Per-channel output mask for the current layer
    input  logic [L1_BIAS_WIDTH-1:0]      preload_mask_i,

    // Bias vector output to the Systolic Array
    output logic signed [WORD_W-1:0]      l1_bias_data_o [L1_BIAS_WIDTH]
);

    // Physical Memory: 16-deep FIFO, each entry is a 16-channel vector
    logic signed [WORD_W-1:0] mem [L1_BIAS_DEPTH][L1_BIAS_WIDTH];

    // Unified pointers with wrap-around bit for status detection
    logic [L1_BIAS_AW:0] wr_ptr;
    logic [L1_BIAS_AW:0] rd_ptr;

    // -------------------------------------------------------------------------
    // FIFO Status Logic
    // -------------------------------------------------------------------------
    // Empty: Read and Write pointers are identical
    assign l1_bias_empty_o = (wr_ptr == rd_ptr);

    // Full: Indices match but wrap-around bits differ
    assign l1_bias_full_o  = (wr_ptr[L1_BIAS_AW] != rd_ptr[L1_BIAS_AW]) &&
                             (wr_ptr[L1_BIAS_AW-1:0] == rd_ptr[L1_BIAS_AW-1:0]);

    // -------------------------------------------------------------------------
    // Write Logic with Per-Channel Masking
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : write_fifo
        if (!rst_async_n_i) begin
            wr_ptr <= '0;
        end else begin
            // Write incoming L2 data if FIFO is not full
            if (l2_bias_valid_i && !l1_bias_full_o) begin
                for (int i = 0; i < L1_BIAS_WIDTH; i++) begin
                    // Only write to channels enabled by the L2 write mask.
                    // Unmasked channels are set to 0 to prevent data leakage.
                    if (l2_bias_we_i[i]) begin
                        mem[wr_ptr[L1_BIAS_AW-1:0]][i] <= l2_bias_data_i[i];
                    end else begin
                        mem[wr_ptr[L1_BIAS_AW-1:0]][i] <= '0;
                    end
                end
                // Increment write pointer for the entire vector
                wr_ptr <= wr_ptr + 1'b1;
            end
        end
    end : write_fifo

    // -------------------------------------------------------------------------
    // Read Pointer Update (Pop)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : read_fifo
        if (!rst_async_n_i) begin
            rd_ptr <= '0;
        end else begin
            // Increment read pointer when Compute Top captures the current vector
            if (preload_pulse_i && !l1_bias_empty_o) begin
                rd_ptr <= rd_ptr + 1'b1;
            end
        end
    end : read_fifo

    // -------------------------------------------------------------------------
    // Output Logic with Operand Isolation (Power Optimization)
    // -------------------------------------------------------------------------
    // First-Word Fall-Through (FWFT): Data at current rd_ptr is always visible.
    // If the channel is masked out, we drive 0 to prevent the PE logic
    // from toggling, effectively saving dynamic power (Operand Isolation).
    always_comb begin
        for (int i = 0; i < L1_BIAS_WIDTH; i++) begin
            if (preload_mask_i[i] && !l1_bias_empty_o) begin
                l1_bias_data_o[i] = mem[rd_ptr[L1_BIAS_AW-1:0]][i];
            end else begin
                // Drive constant 0 for disabled channels or when FIFO is empty
                l1_bias_data_o[i] = '0;
            end
        end
    end

endmodule : l1memory_bias_buffer
