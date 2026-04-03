/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:35
 * @LastEditTime: 2026-03-31 21:32:47
 * @LastEditors: Qiao Zhang
 * @Description: Barrier-Aware Weight Address Generation Unit (AGU).
 *
 *               --- Architectural Intent ---
 *               The Weight AGU is a specialized DMA controller responsible for
 *               streaming kernel weights from L2 Memory to the L1 Weight Buffer.
 *               It operates under a Decoupled Access-Execute (DAE) framework,
 *               using a "Barrier" mechanism to synchronize across Input Channel (IC)
 *               boundaries in 3D convolutions.
 *
 *               --- Key Features ---
 *               1. IC Boundary Barrier: Prevents the AGU from over-fetching weights
 *                  for the next channel until the Top FSM confirms the hardware
 *                  is ready (via 'ctrl_switch_pulse_i').
 *               2. Flow Control: Respects L1 Buffer backpressure ('almost_full')
 *                  to prevent FIFO overflow.
 *               3. Linear Addressing: Generates continuous L2 addresses for
 *                  efficient SRAM bursting.
 * @FilePath: /thesis/hardware/rtl/csu/csu_agu_weight.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_weight (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From Shadow Registers / RegFile)
    // ====================================================================
    input  logic                        start_pulse_i,      // Global task trigger
    input  logic                        is_multi_ic_i,      // 1: 3D Conv (Multi-IC); 0: 2D Conv/FC
    input  logic [L2_WEIGHT_AW-1:0]     wgt_base_addr_i,    // Starting address in L2 Weight Memory
    input  logic [HALFWORD_W-1:0]       win_fetch_len_i,    // Elements per IC (e.g., K*K)
    input  logic [HALFWORD_W-1:0]       ic_num_i,           // Total number of input channels

    // ====================================================================
    // 2. Synchronization & Flow Control (Handshake with Top FSM)
    // ====================================================================
    // Synchronous barrier release: Triggered by Top FSM to start next IC fetch
    input  logic                        ctrl_switch_pulse_i,
    // Backpressure from L1 Weight FIFO: High indicates L1 is nearing capacity
    input  logic                        l1_wgt_almost_full_i,

    // ====================================================================
    // 3. Producer Interface (L2 Weight Buffer Request)
    // ====================================================================
    output logic                        l2_wgt_rd_en_o,
    output logic [L2_WEIGHT_AW-1:0]     l2_wgt_addr_o,

    // ====================================================================
    // 4. Status Feedback (To RegFile & Top FSM)
    // ====================================================================
    // Pulse indicating one IC's worth of weights has been fetched
    output logic                        ic_fetch_done_o,
    // Status indicating AGU is at an IC barrier, waiting for switch signal
    output logic                        agu_switch_ready_o,
    // Pulse indicating all weights for the current Tile task are fetched
    output logic                        agu_wgt_done_o
);

    // FSM State Definition
    typedef enum logic [1:0] {
        IDLE        = 2'd0, // Resting state
        FETCH_WIN   = 2'd1, // Active streaming of weights for current IC
        WAIT_SWITCH = 2'd2  // IC Boundary Barrier: Wait for Top FSM synchronization
    } agu_state_t;

    agu_state_t                 state_q, state_d;
    logic [HALFWORD_W-1:0]      win_cnt;        // Local counter for elements within current window
    logic [HALFWORD_W-1:0]      ic_cnt;         // Counter for total input channels processed
    logic [L2_WEIGHT_AW-1:0]    current_addr;   // Incremental L2 memory pointer

    // --------------------------------------------------------------------
    // Data Path - Sequential Logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q      <= IDLE;
            win_cnt      <= '0;
            ic_cnt       <= '0;
            current_addr <= '0;
        end else begin
            state_q <= state_d;

            if (start_pulse_i) begin
                // Atomic initialization of task counters
                current_addr <= wgt_base_addr_i;
                win_cnt      <= '0;
                ic_cnt       <= '0;
            end else begin
                // Increment address and local counter on successful L2 read
                if (l2_wgt_rd_en_o) begin
                    current_addr <= current_addr + 1'b1;
                    win_cnt      <= win_cnt + 1'b1;
                end

                // Reset window counter and increment channel counter upon barrier release
                if (state_q == WAIT_SWITCH && ctrl_switch_pulse_i) begin
                    win_cnt <= '0;
                    ic_cnt  <= ic_cnt + 1'b1;
                end
            end
        end
    end

    // --------------------------------------------------------------------
    // Control Path - Combinational Logic
    // --------------------------------------------------------------------
    always_comb begin
        // Default assignments to prevent latches
        state_d            = state_q;
        l2_wgt_rd_en_o     = 1'b0;
        agu_wgt_done_o     = 1'b0;
        ic_fetch_done_o    = 1'b0;
        agu_switch_ready_o = 1'b0;

        case (state_q)
            IDLE: begin
                // Start fetching if a valid length is provided
                if (start_pulse_i && (win_fetch_len_i != 0)) begin
                    state_d = FETCH_WIN;
                end
            end

            FETCH_WIN: begin
                // Issue read request if L1 Buffer has capacity
                if (!l1_wgt_almost_full_i) begin
                    l2_wgt_rd_en_o = 1'b1;
                end

                // Check for completion of the current spatial window (IC)
                if ((win_cnt == win_fetch_len_i - 1'b1) && !l1_wgt_almost_full_i) begin
                    ic_fetch_done_o = 1'b1;

                    // Check if this was the final input channel
                    if (!is_multi_ic_i || (ic_cnt == ic_num_i - 1'b1)) begin
                        agu_wgt_done_o = 1'b1; // Total task complete
                        state_d        = IDLE;
                    end else begin
                        // Enter barrier state to wait for Top FSM synchronization
                        state_d        = WAIT_SWITCH;
                    end
                end
            end

            WAIT_SWITCH: begin
                // Signal to Top FSM that AGU has reached the barrier and is ready to switch
                agu_switch_ready_o = 1'b1;

                // Resume fetching once the Top FSM pulses the release signal
                if (ctrl_switch_pulse_i) begin
                    state_d = FETCH_WIN;
                end
            end

            default: state_d = IDLE;
        endcase
    end

    // --------------------------------------------------------------------
    // Continuous Assignments
    // --------------------------------------------------------------------
    assign l2_wgt_addr_o = current_addr;

endmodule : csu_agu_weight
