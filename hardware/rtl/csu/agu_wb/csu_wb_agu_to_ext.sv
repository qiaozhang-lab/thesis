/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:18:57
 * @LastEditTime: 2026-04-01 10:22:34
 * @LastEditors: Qiao Zhang
 * @Description: Level-2 Write-Back Address Generation Unit (WB-EXT-AGU).
 *
 *               --- Architectural Role ---
 *               This module acts as the "Export Gatekeeper" of the accelerator. It
 *               manages the transfer of normalized tile data from the L2 OFMap
 *               Buffer to external system memory (DRAM). It is a Level-2 AGU
 *               within the Decoupled Access-Execute (DAE) framework.
 *
 *               --- De-interleaving & Spatial Mapping ---
 *               Hardware compute cores typically produce data in interleaved channel
 *               formats (e.g., 16 parallel channels). Software/DRAM usually expects
 *               linear tensors (NCHW or NHWC). This AGU implements a 4-parameter
 *               affine address generator to perform on-the-fly de-shuffling:
 *               1. saddr:   Global Base address in DRAM.
 *               2. istride: Jump between output channel planes (Image Stride).
 *               3. lstride: Jump between spatial rows (Line Stride).
 *               4. Address = saddr + (col_idx * istride) + (row_idx * lstride).
 *
 *               --- Flow Control ---
 *               Uses a standard Ready/Valid handshake to interface with the
 *               System-Level DMA (AXI/AHB Master).
 * @FilePath: /thesis/hardware/rtl/csu/csu_wb_agu_to_ext.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"

module csu_wb_agu_to_ext (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Launch Control (From CSU Sync FSM)
    // ====================================================================
    // Triggered when OFMap Buffer is full or Pooling operation is finalized
    input  logic                        start_pulse_i,

    // ====================================================================
    // 2. Mapping Parameters (From CSU Shadow Registers)
    // ====================================================================
    input  logic [WORD_W-1:0]           wb_ext_saddr_i,   // Base destination address in DRAM
    input  logic [WORD_W-1:0]           wb_ext_istride_i, // Offset between different Output Channels
    input  logic [WORD_W-1:0]           wb_ext_lstride_i, // Offset between spatial rows (Image Width)
    input  logic [3:0]                  activate_row_i,   // Valid rows to export (up to 16)
    input  logic [3:0]                  activate_col_i,   // Valid Output Channels (OC) to export (up to 16)

    // ====================================================================
    // 3. System DMA Handshake (Master Interface)
    // ====================================================================
    input  logic                        dma_ready_i,      // External DMA/Bus ready to accept request
    output logic                        dma_valid_o,      // Valid request strobe to System DMA
    output logic [WORD_W-1:0]           dma_addr_o,       // Calculated target DRAM address

    // ====================================================================
    // 4. Buffer Feedback (Source Interface)
    // ====================================================================
    output logic [3:0]                  buf_rd_addr_o,    // Row index for OFMap Buffer read
    output logic [3:0]                  buf_rd_col_o,     // Channel index for OFMap Buffer muxing

    // ====================================================================
    // 5. Status Feedback (To Top-Level FSM)
    // ====================================================================
    // Pulse indicating the entire tile has been dispatched to the System DMA
    output logic                        agu_ext_done_o
);

    // FSM State Definition
    // FETCH: Present address and wait for bus handshake
    // NEXT:  Update counters and pipeline address calculation
    typedef enum logic [1:0] {IDLE, FETCH, NEXT} state_t;
    state_t state_q, state_d;

    // Nested Loop Counters (Traverses the 16x16 local buffer)
    logic [3:0] row_cnt, col_cnt;

    // --------------------------------------------------------------------
    // Data Path - Counter Management (Sequential)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q <= IDLE;
            row_cnt <= '0;
            col_cnt <= '0;
        end else begin
            state_q <= state_d;

            if (start_pulse_i) begin
                // Atomic reset of counters for the new task
                row_cnt <= '0;
                col_cnt <= '0;
            end
            else if (state_q == NEXT) begin
                // Nested loop logic: Traverse Columns (Channels) first, then Rows
                if (col_cnt == activate_col_i - 4'd1) begin
                    col_cnt <= '0;
                    row_cnt <= row_cnt + 4'd1;
                end else begin
                    col_cnt <= col_cnt + 4'd1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Control Path - FSM & Handshake Logic (Combinational)
    // --------------------------------------------------------------------
    always_comb begin
        state_d        = state_q;
        dma_valid_o    = 1'b0;
        agu_ext_done_o = 1'b0;

        case (state_q)
            IDLE: begin
                if (start_pulse_i) state_d = FETCH;
            end

            FETCH: begin
                // Maintain valid request until the bus/DMA acknowledges (Ready-Valid)
                dma_valid_o = 1'b1;

                if (dma_ready_i) begin
                    // Termination Condition: Check if the last pixel of the tile is sent
                    if (row_cnt == activate_row_i - 4'd1 && col_cnt == activate_col_i - 4'd1) begin
                        agu_ext_done_o = 1'b1;
                        state_d        = IDLE;
                    end else begin
                        state_d        = NEXT;
                    end
                end
            end

            // Transition state to allow for math logic to settle (Pipeline stage)
            NEXT: state_d = FETCH;

            default: state_d = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Address Mapping Engine (Continuous Assignment)
    // --------------------------------------------------------------------
    // Core Formula: Maps 2D Buffer coordinates to 1D Linear DRAM space.
    // Supports arbitrary de-interleaving based on stride parameters.
    assign dma_addr_o    = wb_ext_saddr_i + (col_cnt * wb_ext_istride_i) + (row_cnt * wb_ext_lstride_i);

    // OFMap Buffer Read Pointers
    assign buf_rd_addr_o = row_cnt;
    assign buf_rd_col_o  = col_cnt;

endmodule : csu_wb_agu_to_ext
