/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:17:16
 * @LastEditTime: 2026-04-05 17:14:34
 * @LastEditors: Qiao Zhang
 * @Description: Level-3 Write-Back Address Generation Unit (WB-AGU) to External DMA.
 *
 * - - -        ARCHITECTURAL ROLE:     - - -
 * This AGU bridges the internal L2 OFMap Buffer and the system DMA. It supports
 * both direct write-back (16 rows) and pooled write-back (single rows) by
 * utilizing a flexible multi-burst control logic.
 *
 * - - -        KEY FEATURES:           - - -
 * 1. Global Tracking: Maintains a `global_row_cnt` across multiple bursts to
 *    correctly calculate DRAM offsets using Line Stride (lstride).
 * 2. Multi-Burst Support: Triggered by `burst_req_i` with a programmable
 *    `burst_len_i` to handle different tiling or pooling scenarios.
 * 3. Pipeline Sync: Explicitly manages the 1-cycle SRAM read-to-valid delay
 *    to ensure high-throughput transfers without data duplication.
 * 4. Flow Control: Fully handshaked with the system DMA using valid/ready signals.
 *
 * @FilePath: /thesis/hardware/rtl/csu/agu_wb/csu_wb_agu_to_buf.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"

module csu_wb_agu_to_ext (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. Configuration & Task Control
    // -------------------------------------------------------------------------
    input  logic                        task_start_i,   // Pulse: Clears global counters for a new task
    input  logic                        burst_req_i,    // Pulse: Triggers a single burst transfer sequence
    input  logic [4:0]                  burst_len_i,    // Rows per burst (e.g., 1 for Pooling, 16 for Direct)
    input  logic [WORD_W-1:0]           wb_ext_saddr_i,   // External base start address in DRAM
    input  logic [WORD_W-1:0]           wb_ext_lstride_i, // Line stride (address offset between rows)

    // -------------------------------------------------------------------------
    // 2. System DMA Handshake
    // -------------------------------------------------------------------------
    input  logic                        dma_ready_i,    // Ready signal from External DMA
    output logic                        dma_valid_o,    // Valid strobe to External DMA
    output logic [WORD_W-1:0]           dma_addr_o,     // Calculated DRAM row address

    // -------------------------------------------------------------------------
    // 3. Internal Buffer (Source) Interface
    // -------------------------------------------------------------------------
    output logic                        buf_rd_en_o,    // Read enable to L2 OFMap Buffer
    output logic [3:0]                  buf_rd_addr_o,  // 4-bit local row index (0-15)

    // -------------------------------------------------------------------------
    // 4. Status Feedback
    // -------------------------------------------------------------------------
    output logic                        agu_ext_done_o  // Pulse: Current burst transfer completed
);

    // FSM States
    typedef enum logic [1:0] {
        ST_IDLE,  // Awaiting burst trigger
        ST_FETCH  // Executing row-by-row DMA transfer
    } state_t;

    state_t state_q, state_d;

    // Control Registers
    logic [15:0] global_row_cnt; // Persists across multiple bursts to calculate DRAM offset
    logic [4:0]  rd_addr_q;      // Local SRAM read pointer for the current burst
    logic [4:0]  out_cnt_q;      // Count of rows successfully accepted by DMA in current burst
    logic        valid_q;        // Pipeline register indicating data fetched from SRAM is ready

    // -------------------------------------------------------------------------
    // Sequential Control Logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : seq_logic
        if (!rst_async_n_i) begin
            state_q        <= ST_IDLE;
            global_row_cnt <= '0;
            rd_addr_q      <= '0;
            out_cnt_q      <= '0;
            valid_q        <= 1'b0;
        end else begin
            state_q <= state_d;

            if (task_start_i) begin
                // Global Reset: Only triggered once per Tile/Layer task
                global_row_cnt <= '0;
                rd_addr_q      <= '0;
                out_cnt_q      <= '0;
                valid_q        <= 1'b0;
            end else if (state_q == ST_IDLE && burst_req_i) begin
                // Burst Initialization: Reset local pointers for a new sub-transfer
                rd_addr_q <= '0;
                out_cnt_q <= '0;
                valid_q   <= 1'b0;
            end else if (state_q == ST_FETCH) begin
                // A. Handshake Success: Row committed to external memory
                if (dma_valid_o && dma_ready_i) begin
                    out_cnt_q      <= out_cnt_q + 5'd1;
                    global_row_cnt <= global_row_cnt + 16'd1;
                end

                // B. SRAM Read Enable: Advance local read address
                if (buf_rd_en_o) begin
                    rd_addr_q <= rd_addr_q + 5'd1;
                end

                // C. Data Valid Logic: Handles 1-cycle SRAM read latency
                if (buf_rd_en_o) begin
                    valid_q <= 1'b1;
                end else if (dma_valid_o && dma_ready_i) begin
                    valid_q <= 1'b0;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Combinational Flow Control & FSM
    // -------------------------------------------------------------------------
    always_comb begin : fsm_comb
        state_d        = state_q;
        buf_rd_en_o    = 1'b0;
        dma_valid_o    = valid_q;
        agu_ext_done_o = 1'b0;

        case (state_q)
            ST_IDLE: begin
                // Ensure task_start_i has priority to prevent simultaneous triggering
                if (burst_req_i && !task_start_i) begin
                    state_d = ST_FETCH;
                end
            end

            ST_FETCH: begin
                // 1. Prefetch Logic: Issue read if burst limit not reached and pipeline is clear
                if (rd_addr_q < burst_len_i) begin
                    if (!valid_q || dma_ready_i) begin
                        buf_rd_en_o = 1'b1;
                    end
                end

                // 2. Completion Logic: Exit when the required number of rows is delivered
                if (out_cnt_q == burst_len_i) begin
                    agu_ext_done_o = 1'b1;
                    state_d        = ST_IDLE;
                    dma_valid_o    = 1'b0;
                end
            end

            default: state_d = ST_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    // Address Mapping
    // -------------------------------------------------------------------------
    // External DRAM Address: Calculated using the persistent global row count
    assign dma_addr_o    = wb_ext_saddr_i + (global_row_cnt * wb_ext_lstride_i);

    // Internal SRAM Address: Local burst pointer (truncated to 4-bit buffer depth)
    assign buf_rd_addr_o = rd_addr_q[3:0];

endmodule : csu_wb_agu_to_ext
