/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:17:16
 * @LastEditTime: 2026-04-05 17:59:35
 * @LastEditors: Qiao Zhang
 * @Description: Main Control State Machine for L1 Memory and Compute Synchronization.
 *        Manages the hardware execution lifecycle including data preloading,
 *        systolic computing, channel switching, and result draining.
 * @FilePath: /thesis/hardware/rtl/csu/ctrl/csu_main_fsm.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_main_fsm (
    input   logic                       clk_i,
    input   logic                       rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. Task Configuration & Global Control
    // -------------------------------------------------------------------------
    input   logic                       start_pulse_i,   // Trigger for a new tile task
    input   logic                       fc_mode_i,       // 1: Fully-Connected, 0: CONV mode
    input   logic [WORD_W-1:0]          fc_cycles_num_i, // Duration for FC processing
    input   logic [KERNEL_WIDTH-1:0]    kernel_w_i,
    input   logic [KERNEL_WIDTH-1:0]    kernel_h_i,
    input   logic                       is_multi_input_channels_i, // Enable IC switching logic
    input   logic [BYTE_W-1:0]          conv_multi_win_num_i,      // Number of ICs per tile
    input   logic                       is_last_layer_compute_i,   // Task completion flag
    input   logic                       agu_switch_ready_i,        // AGU barrier status
    output  logic                       ctrl_switch_pulse_o,       // Trigger for IC AGU switch
    output  logic                       reg_switch_en_o,           // Enable status update
    output  logic                       busy_o,                    // CSU active status

    // -------------------------------------------------------------------------
    // 2. L1 Memory Handshake Interfaces
    // -------------------------------------------------------------------------
    input   logic                       l1_bias_empty_i,
    input   logic                       l1_bias_full_i,
    output  logic                       l1_bias_pop_o,

    input   logic                       l1_weight_empty_i,
    output  logic                       l1_weight_pop_o,
    output  logic                       l1_weight_reload_o,

    input   logic                       l1_ifmap_empty_i,
    output  logic                       l1_ifmap_pop_o,
    output  logic                       l1_ifmap_reload_o,
    input   logic                       conv_row_has_fed_i,
    input   logic                       conv_win_has_fed_i,

    // -------------------------------------------------------------------------
    // 3. Compute Core Control
    // -------------------------------------------------------------------------
    output  logic                       compute_preload_o, // Trigger bias/weight latch in PEs
    output  logic                       compute_drain_o,   // Trigger result extraction
    output  logic                       compute_win_done_o, // Signal window processing completion
    output  logic                       compute_wb_start_o, // Trigger external write-back
    input   logic                       compute_wb_done_i   // Write-back completion status
);

    // Timing Constants
    localparam logic [7:0] COMPUTE_DRAIN_NUM = 8'(BANK_NUM_H);
    localparam logic [7:0] PRELOAD_WAIT_NUM  = 8'(BANK_NUM_H);

    // State Machine Types
    typedef enum logic [2:0] {
        ST_IDLE          = 3'd0,
        ST_RELOAD        = 3'd1,
        ST_WAIT_DATA     = 3'd2,
        ST_PRELOAD_PULSE = 3'd3,
        ST_COMPUTE       = 3'd4,
        ST_SWITCH        = 3'd5,
        ST_DRAIN         = 3'd6,
        ST_WB            = 3'd7
    } csu_l1ctrl_t;

    csu_l1ctrl_t state_curr, state_next;

    // Internal Control Registers & Counters
    logic [7:0]      more_cycles2win_num;
    logic [7:0]      more_cycles2win_cnt;
    logic [7:0]      preload_wait_cnt;
    logic            preload_wait_done;
    logic [7:0]      conv_multi_win_cnt;
    logic            conv_multi_win_done;
    logic [WORD_W-1:0] fc_cycles_cnt;
    logic            fc_cycles_done;
    logic [7:0]      compute_drain_cnt;
    logic            compute_drain_done;
    logic            next_ifmap_pop;
    logic            conv_win_has_fed_latch;

    // Combinational Width Calculations
    always_comb begin
        more_cycles2win_num = 8'(BANK_NUM_W) - 8'd1;
    end

    // -------------------------------------------------------------------------
    // State Transitions
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) state_curr <= ST_IDLE;
        else                state_curr <= state_next;
    end

    always_comb begin : next_state_logic
        state_next = state_curr;
        case (state_curr)
            ST_IDLE:          if (start_pulse_i) state_next = ST_RELOAD;

            ST_RELOAD:        state_next = ST_WAIT_DATA;

            ST_WAIT_DATA:     if (!l1_bias_empty_i && !l1_weight_empty_i && !l1_ifmap_empty_i)
                                  state_next = ST_PRELOAD_PULSE;

            ST_PRELOAD_PULSE: if (preload_wait_done) state_next = ST_COMPUTE;

            ST_COMPUTE: begin
                if (fc_mode_i) begin
                    if (fc_cycles_done) state_next = ST_DRAIN;
                end else begin
                    if (compute_win_done_o) begin
                        if (is_multi_input_channels_i && (conv_multi_win_cnt < conv_multi_win_num_i - 1'b1))
                            state_next = ST_SWITCH;
                        else
                            state_next = ST_DRAIN;
                    end
                end
            end

            ST_SWITCH: begin
                if (agu_switch_ready_i) begin
                    if (conv_multi_win_done) state_next = ST_DRAIN;
                    else                     state_next = ST_COMPUTE;
                end
            end

            ST_DRAIN: if (compute_drain_done) state_next = ST_WB;

            ST_WB:    if (compute_wb_done_i) begin
                          if (is_last_layer_compute_i) state_next = ST_IDLE;
                          else begin
                              // For 3D Convolution or FC, a full reload is required.
                              // 2D convolution with single-IC can skip reload and wait for data.
                              if (!fc_mode_i && !is_multi_input_channels_i)
                                  state_next = ST_WAIT_DATA;
                              else
                                  state_next = ST_RELOAD;
                          end
                      end
            default: state_next = ST_IDLE;
        endcase
    end

    // -------------------------------------------------------------------------
    // Control Signal Generation (Combinational)
    // -------------------------------------------------------------------------
    always_comb begin : comb_output_logic
        {preload_wait_done, compute_preload_o, l1_bias_pop_o, l1_weight_pop_o} = '0;
        {l1_ifmap_pop_o, l1_weight_reload_o, l1_ifmap_reload_o, conv_multi_win_done} = '0;
        {compute_wb_start_o, compute_win_done_o, compute_drain_o, fc_cycles_done} = '0;
        {compute_drain_done, ctrl_switch_pulse_o, reg_switch_en_o} = '0;

        case (state_curr)
            ST_IDLE: reg_switch_en_o = 1'b1;

            ST_RELOAD: begin
                l1_weight_reload_o = 1'b1;
                l1_ifmap_reload_o  = 1'b1;
            end

            ST_WAIT_DATA: reg_switch_en_o = 1'b1;

            ST_PRELOAD_PULSE: begin
                // Synchronous preloading of bias and weight stationary registers in PEs
                compute_preload_o = (preload_wait_cnt == 8'd0);
                l1_bias_pop_o     = (preload_wait_cnt == 8'd0);
                if (preload_wait_cnt == PRELOAD_WAIT_NUM) preload_wait_done = 1'b1;
            end

            ST_COMPUTE: begin
                if (fc_mode_i) begin
                    if (!l1_weight_empty_i && !l1_ifmap_empty_i) begin
                        l1_weight_pop_o = 1'b1;
                        l1_ifmap_pop_o  = 1'b1;
                    end
                    if (fc_cycles_cnt == (fc_cycles_num_i - 1'b1)) fc_cycles_done = 1'b1;
                end else begin
                    // Phase 1: Active Popping from L1 FIFOs
                    // Phase 2: Draining from Skew Engines (After conv_win_has_fed_latch)
                    if (conv_win_has_fed_latch) begin
                        if (more_cycles2win_cnt == (more_cycles2win_num - 8'd1))
                            compute_win_done_o = 1'b1;
                    end else begin
                        if (!l1_weight_empty_i && (next_ifmap_pop ? (!l1_ifmap_empty_i) : 1'b1)) begin
                            l1_weight_pop_o = 1'b1;
                            l1_ifmap_pop_o  = next_ifmap_pop;
                        end
                    end
                end
            end

            ST_SWITCH: begin
                ctrl_switch_pulse_o = 1'b1; // Trigger IC switch barrier
                l1_weight_reload_o  = 1'b1;
                l1_ifmap_reload_o   = 1'b1;
                if (!fc_mode_i && conv_multi_win_cnt == (8'(conv_multi_win_num_i) - 8'd1))
                    conv_multi_win_done = 1'b1;
            end

            ST_DRAIN: begin
                compute_drain_o = 1'b1; // Staggered vertical drain from array
                if (compute_drain_cnt == (COMPUTE_DRAIN_NUM - 8'd1)) begin
                    compute_drain_done = 1'b1;
                    compute_wb_start_o = 1'b1; // Pulse to trigger external write-back AGU
                end
            end

            default: ;
        endcase
    end

    // -------------------------------------------------------------------------
    // Counter & Latency Management
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : counter_logic
        if (!rst_async_n_i) begin
            {preload_wait_cnt, busy_o, more_cycles2win_cnt}    <= '0;
            {conv_win_has_fed_latch, conv_multi_win_cnt}       <= '0;
            {fc_cycles_cnt, compute_drain_cnt, next_ifmap_pop} <= '0;
            next_ifmap_pop <= 1'b1;
        end else begin
            // Automatic reset of local counters when exiting specific states
            if (state_curr != ST_COMPUTE) begin
                fc_cycles_cnt           <= '0;
                more_cycles2win_cnt     <= '0;
                conv_win_has_fed_latch  <= 1'b0;
                next_ifmap_pop          <= 1'b1;
            end

            if (state_curr != ST_PRELOAD_PULSE) preload_wait_cnt <= '0;
            if (state_curr != ST_DRAIN)         compute_drain_cnt <= '0;
            if (state_curr == ST_DRAIN || state_curr == ST_IDLE) conv_multi_win_cnt <= '0;

            case (state_curr)
                ST_IDLE: busy_o <= 1'b0;

                ST_RELOAD, ST_WAIT_DATA: busy_o <= 1'b1;

                ST_PRELOAD_PULSE: preload_wait_cnt <= preload_wait_cnt + 8'd1;

                ST_COMPUTE: begin
                    if (!fc_mode_i) begin
                        if (conv_win_has_fed_i || conv_win_has_fed_latch) begin
                            conv_win_has_fed_latch <= 1'b1;
                            more_cycles2win_cnt    <= more_cycles2win_cnt + 8'd1;
                        end else begin
                            // Handshake for L1 Shift Register pop behavior
                            if (conv_row_has_fed_i)  next_ifmap_pop <= 1'b1;
                            else if (l1_ifmap_pop_o) next_ifmap_pop <= 1'b0;
                        end
                    end else begin
                        if (!l1_weight_empty_i && !l1_ifmap_empty_i)
                            fc_cycles_cnt <= fc_cycles_cnt + 1'b1;
                    end
                end

                ST_SWITCH: begin
                    if (agu_switch_ready_i) conv_multi_win_cnt <= conv_multi_win_cnt + 1'b1;
                end

                ST_DRAIN: compute_drain_cnt <= compute_drain_cnt + 8'd1;

                default: ;
            endcase
        end
    end

endmodule : csu_main_fsm
