/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:47
 * @LastEditTime: 2026-04-05 16:49:29
 * @LastEditors: Qiao Zhang
 * @Description:  Bias Address Generation Unit (AGU) for the Control & Status Unit.
 *        Executes atomic single-vector parallel fetches from L2 to L1.
 * @FilePath: /thesis/hardware/rtl/csu/agu_l2/csu_agu_bias.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_bias (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Configuration & Trigger
    input  logic [L2_BIAS_AW-1:0]       reg_bias_base_addr_i, // Start address in L2 Bias SRAM
    input  logic                        bias_fetch_start_i,   // Trigger for a new tile fetch
    output logic                        bias_fetch_done_o,    // Pulse indicating fetch completion

    // L2 Interface (Source)
    output logic                        agu_l2_bias_rd_en_o,
    output logic [L2_BIAS_AW-1:0]       agu_l2_bias_rd_addr_o,

    // L1 Interface (Destination)
    output logic                        agu_l1_bias_push_o,
    input  logic                        l1_bias_full_i
);

    // -------------------------------------------------------------------------
    // State Machine Definitions
    // -------------------------------------------------------------------------
    typedef enum logic {
        ST_IDLE,  // Wait for the CSU to trigger a fetch
        ST_FETCH  // Execute the atomic single-vector transfer
    } state_t;

    state_t state_q, state_d;

    // -------------------------------------------------------------------------
    // FSM State Transition Logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q <= ST_IDLE;
        end else begin
            state_q <= state_d;
        end
    end

    // -------------------------------------------------------------------------
    // FSM Next-State & Control Logic
    // -------------------------------------------------------------------------
    always_comb begin
        state_d           = state_q;
        bias_fetch_done_o = 1'b0;

        case (state_q)
            ST_IDLE: begin
                if (bias_fetch_start_i) begin
                    state_d = ST_FETCH;
                end
            end

            ST_FETCH: begin
                /**
                 * Architectural Note:
                 * The compute core parallel-loads the bias vector and then
                 * shifts it serially. Therefore, the AGU only needs to push
                 * ONE dense vector per Tile Task.
                 */
                if (!l1_bias_full_i) begin
                    state_d           = ST_IDLE;
                    bias_fetch_done_o = 1'b1;
                end
            end

            default: state_d = ST_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    // Output Signal Generation
    // -------------------------------------------------------------------------
    // Enable read from L2 only when in FETCH state and L1 is ready to accept
    assign agu_l2_bias_rd_en_o   = (state_q == ST_FETCH) && !l1_bias_full_i;

    // Address remains static at the base for the atomic parallel fetch
    assign agu_l2_bias_rd_addr_o = reg_bias_base_addr_i;

    // Pushing to L1 is synchronized with the L2 read enable
    assign agu_l1_bias_push_o    = agu_l2_bias_rd_en_o;

endmodule : csu_agu_bias
