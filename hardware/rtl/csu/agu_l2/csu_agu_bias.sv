/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:47
 * @LastEditTime: 2026-04-01 21:33:43
 * @LastEditors: Qiao Zhang
 * @Description:  CSU Bias Address Generation Unit (AGU).
 *               - MATCHES SHIFT REGISTER INJECTION: Vector fetches exactly ONCE per tile.
 *               - The 16 elements are loaded in parallel and shifted serially inside Compute Top.
 * @FilePath: /thesis/hardware/rtl/csu/agu_l2/csu_agu_bias.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_bias (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic[L2_BIAS_AW-1:0]        reg_bias_base_addr_i,
    input  logic                        bias_fetch_start_i,
    output logic                        bias_fetch_done_o,

    output logic                        agu_l2_bias_rd_en_o,
    output logic [L2_BIAS_AW-1:0]       agu_l2_bias_rd_addr_o,

    output logic                        agu_l1_bias_push_o,
    input  logic                        l1_bias_full_i
);

    typedef enum logic {
        IDLE,   // Waiting for the fetch trigger
        FETCH   // Atomic single-vector fetch
    } state_t;

    state_t state_q, state_d;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) state_q <= IDLE;
        else                state_q <= state_d;
    end

    always_comb begin
        state_d             = state_q;
        bias_fetch_done_o   = 1'b0;

        case (state_q)
            IDLE: begin
                if (bias_fetch_start_i) state_d = FETCH;
            end
            FETCH: begin
                // Since Compute_top parallel loads and shifts internally,
                // we ONLY need to push ONE dense vector per Tile Task!
                if (!l1_bias_full_i) begin
                    state_d           = IDLE;
                    bias_fetch_done_o = 1'b1;
                end
            end
            default: state_d = IDLE;
        endcase
    end

    // Only active during FETCH and when FIFO can accept data
    assign agu_l2_bias_rd_en_o   = (state_q == FETCH) && !l1_bias_full_i;
    // Base address ONLY (No counter needed!)
    assign agu_l2_bias_rd_addr_o = reg_bias_base_addr_i;
    assign agu_l1_bias_push_o    = agu_l2_bias_rd_en_o;

endmodule : csu_agu_bias
