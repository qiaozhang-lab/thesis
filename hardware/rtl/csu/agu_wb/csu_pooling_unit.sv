/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:26:12
 * @LastEditTime: 2026-04-05 17:07:55
 * @LastEditors: Qiao Zhang
 * @Description: Dynamic 2x2 Spatial Pooling Unit (Max/Average).
 *        Performs spatial downsampling on the OFMap results. Supports dynamic
 *        tile boundaries and automated padding/masking for partial tiles.
 *
 * @FilePath: /thesis/hardware/rtl/csu/agu_wb/csu_pooling_unit.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_pooling_unit (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. Control & Parameter Interface
    // -------------------------------------------------------------------------
    input  logic                        pool_start_i,    // Trigger to start processing a tile
    input  logic                        is_odd_row_i,    // 0: Even row (buffer only), 1: Odd row (reduce & export)
    input  logic                        pool_type_i,     // 0: MAX Pooling, 1: AVERAGE Pooling

    // Dynamic Boundary Parameters (for partial tiles)
    input  logic [15:0]                 activate_row_i,  // Effective Output Channels (OC) to process
    input  logic [15:0]                 activate_col_i,  // Effective horizontal pixels after pooling

    // -------------------------------------------------------------------------
    // 2. OFMap Buffer Interface (Source)
    // -------------------------------------------------------------------------
    output logic                        buf_rd_en_o,
    output logic [3:0]                  buf_rd_addr_o,
    input  logic signed [BYTE_W-1:0]    buf_rd_data_i [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 3. Export Interface (Destination)
    // -------------------------------------------------------------------------
    output logic                        pool_to_ext_req_o, // Request for external DMA write-back
    output logic                        pool_out_valid_o,
    output logic signed [BYTE_W-1:0]    pool_out_data_o [8],
    output logic [3:0]                  pool_out_oc_idx_o,
    output logic                        pool_done_o
);

    // Internal Line Buffer: Stores horizontal reduction results for vertical step
    // 16 Output Channels x 8 Pixels
    logic signed [BYTE_W-1:0] line_buf [16][8];

    typedef enum logic [1:0] {ST_IDLE, ST_PROCESS, ST_DONE} state_t;
    state_t state_q, state_d;
    logic [3:0] oc_cnt;

    // -------------------------------------------------------------------------
    // A. Horizontal Pooling Operation (1x2 Reduction)
    // -------------------------------------------------------------------------
    // Performs parallel Max/Avg reduction on pairs of pixels in the 16-wide row.
    logic signed [BYTE_W-1:0] h_pooled [8];

    always_comb begin : horizontal_reduction
        for (int i = 0; i < 8; i++) begin
            // Boundary Check: Only pool pixels within the active column range
            if (i < (32)'(activate_col_i)) begin
                if (pool_type_i == 1'b0) begin : gen_max
                    h_pooled[i] = (buf_rd_data_i[2*i] > buf_rd_data_i[2*i+1]) ?
                                   buf_rd_data_i[2*i] : buf_rd_data_i[2*i+1];
                end else begin : gen_avg
                    h_pooled[i] = (buf_rd_data_i[2*i] + buf_rd_data_i[2*i+1]) >>> 1;
                end
            end else begin
                h_pooled[i] = '0; // Mask out-of-boundary columns
            end
        end
    end : horizontal_reduction

    // -------------------------------------------------------------------------
    // B. Main Control FSM
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fsm_seq
        if (!rst_async_n_i) begin
            state_q <= ST_IDLE;
            oc_cnt  <= '0;
        end else begin
            state_q <= state_d;
            if (pool_start_i) begin
                oc_cnt <= '0;
            end else if (state_q == ST_PROCESS) begin
                oc_cnt <= oc_cnt + 4'd1;
            end
        end
    end : fsm_seq

    always_comb begin : fsm_comb
        state_d           = state_q;
        buf_rd_en_o       = 1'b0;
        buf_rd_addr_o     = oc_cnt;
        pool_to_ext_req_o = 1'b0;
        pool_done_o       = 1'b0;

        case (state_q)
            ST_IDLE: begin
                if (pool_start_i) state_d = ST_PROCESS;
            end

            ST_PROCESS: begin
                buf_rd_en_o = 1'b1;
                // Terminate based on dynamic channel count (activate_row_i)
                if (oc_cnt == activate_row_i[3:0] - 4'd1) begin
                    state_d = ST_DONE;
                end
            end

            ST_DONE: begin
                pool_done_o = 1'b1;
                // If this was an Odd row, trigger the external DMA write-back
                if (is_odd_row_i) pool_to_ext_req_o = 1'b1;
                state_d = ST_IDLE;
            end

            default: state_d = ST_IDLE;
        endcase
    end : fsm_comb

    // -------------------------------------------------------------------------
    // C. Vertical Integration (2x1 Reduction) & Pipeline Alignment
    // -------------------------------------------------------------------------
    // Delayed registers to align with the 1-cycle read latency of the OFMap buffer.
    logic       process_q;
    logic [3:0] oc_cnt_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : pipe_alignment
        if (!rst_async_n_i) begin
            process_q <= 1'b0;
            oc_cnt_q  <= '0;
        end else begin
            process_q <= (state_q == ST_PROCESS);
            oc_cnt_q  <= oc_cnt;
        end
    end : pipe_alignment

    // 2x1 Vertical Reduction Logic
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : vertical_reduction
        if (!rst_async_n_i) begin
            // Comprehensive Reset: Clear Line Buffer and Output Registers
            for (int i = 0; i < 16; i++) begin
                for (int j = 0; j < 8; j++) line_buf[i][j] <= '0;
            end
            for (int i = 0; i < 8; i++) pool_out_data_o[i] <= '0;
        end else if (process_q) begin
            if (!is_odd_row_i) begin
                // Even Row: Buffer the horizontal reduction results
                line_buf[oc_cnt_q] <= h_pooled;
            end else begin
                // Odd Row: Perform 2x1 reduction with buffered even row data
                for (int i = 0; i < 8; i++) begin
                    if (i < (32)'(activate_col_i)) begin
                        if (pool_type_i == 1'b0) begin : v_max
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] > h_pooled[i]) ?
                                                   line_buf[oc_cnt_q][i] : h_pooled[i];
                        end else begin : v_avg
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] + h_pooled[i]) >>> 1;
                        end
                    end else begin
                        pool_out_data_o[i] <= '0;
                    end
                end
            end
        end
    end : vertical_reduction

    // Output Valid Signal Generation
    logic       pool_valid_q;
    logic [3:0] pool_oc_idx_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : output_valid_seq
        if (!rst_async_n_i) begin
            pool_valid_q  <= 1'b0;
            pool_oc_idx_q <= '0;
        end else begin
            // Valid only on Odd row processing cycles
            pool_valid_q  <= process_q && is_odd_row_i;
            pool_oc_idx_q <= oc_cnt_q;
        end
    end : output_valid_seq

    assign pool_out_valid_o  = pool_valid_q;
    assign pool_out_oc_idx_o = pool_oc_idx_q;

endmodule : csu_pooling_unit
