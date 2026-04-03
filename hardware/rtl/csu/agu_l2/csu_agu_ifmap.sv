/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:03
 * @LastEditTime: 2026-04-02 19:18:50
 * @LastEditors: Qiao Zhang
 * @Description: Barrier-Aware IFMap Address Generation Unit (AGU).
 *
 *               --- Architectural Role ---
 *               The IFMap AGU is a specialized DMA engine responsible for streaming
 *               Input Feature Map (IFMap) rows from L2 Central Memory to the L1
 *               IFMap Buffer. It operates as part of the Decoupled Access-Execute
 *               (DAE) framework, ensuring that data is available just-in-time
 *               for the systolic array.
 *
 *               --- Operational Logic ---
 *               1. Linear Fetching: Assumes the compiler has pre-aligned IFMap
 *                  data in L2 such that spatial rows within an Input Channel (IC)
 *                  are stored contiguously (Addr + 1).
 *               2. Flow Control: Directly monitors the L1 Buffer's 'full' status
 *                  to prevent FIFO overflow and data loss.
 *               3. IC Barrier Synchronization: In 3D convolutions (Multi-IC), the
 *                  AGU pauses at the end of each IC window. It waits for the
 *                  Top-Level FSM to signal a 'SWITCH' before pre-fetching the
 *                  next channel's data.
 * @FilePath: /thesis/hardware/rtl/csu/csu_agu_iomap.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_agu_ifmap (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From Shadow Registers / RegFile)
    // ====================================================================
    input  logic                        start_pulse_i,      // Global task trigger
    input  logic [L2_IFMAP_AW-1:0]      ifmap_base_addr_i,  // Starting L2 address for this Tile
    input  logic [WORD_W-1:0]           fc_len_i,           // full connect fetch length
    input  logic                        fc_mode_i,          // fc mode/ conv mode
    input  logic [BYTE_W-1:0]           k_h_i,              // Rows to fetch per IC (usually Kernel Height)
    input  logic [HALFWORD_W-1:0]       ic_num_i,           // Total input channels to process
    input  logic                        is_multi_ic_i,      // 1: 3D Convolution; 0: 2D Convolution/FC

    // ====================================================================
    // 2. Synchronization & Flow Control (Handshake with Top FSM)
    // ====================================================================
    // Backpressure from L1 IFMap FIFO: Prevents L2-to-L1 overruns
    input  logic                        l1_ifmap_full_i,
    // Barrier Release: Top FSM signal to advance to the next Input Channel
    input  logic                        ctrl_switch_pulse_i,

    // Status: AGU has reached the IC barrier and is ready for the next phase
    output logic                        agu_switch_ready_o,
    // Pulse: Current IC window fetching is complete
    output logic                        ic_fetch_done_o,
    // Pulse: All data for the entire Tile has been successfully fetched
    output logic                        agu_ifmap_done_o,

    // ====================================================================
    // 3. Producer Interface (L2 IOMap Buffer Request)
    // ====================================================================
    output logic                        l2_ifmap_rd_en_o,
    output logic [L2_IFMAP_AW-1:0]      l2_ifmap_addr_o,

    input  logic [HALFWORD_W-1:0]       compute_cnt_i
);

    // FSM State Definition
    typedef enum logic [1:0] {
        IDLE        = 2'd0, // Waiting for start_pulse
        FETCH_WIN   = 2'd1, // Actively streaming rows for the current IC
        WAIT_SWITCH = 2'd2  // Barrier: Waiting for Top FSM to synchronize IC switch
    } agu_state_t;

    agu_state_t              state_q, state_d;

    logic [WORD_W-1:0]       win_cnt;      // Counter for rows fetched within current IC
    logic [WORD_W-1:0]       target_len;   // heterogeneous(fc/conv) mode target fetch length
    logic [HALFWORD_W-1:0]   ic_cnt;       // Counter for total ICs processed
    logic [L2_IFMAP_AW-1:0]  current_addr; // Incremental L2 memory pointer
    logic [L2_IFMAP_AW-1:0]  start_addr;   // Dynamic start address

    always_comb begin
        if (fc_mode_i) begin
            target_len = fc_len_i;
            start_addr = ifmap_base_addr_i;
        end else if (is_multi_ic_i) begin
            target_len = WORD_W'(k_h_i);
            start_addr = ifmap_base_addr_i;
        end else begin
            if (compute_cnt_i == 0) begin
                target_len = WORD_W'(k_h_i);
                start_addr = ifmap_base_addr_i;
            end else begin
                // Backtracking 触发
                target_len = 1;
                start_addr = ifmap_base_addr_i + L2_IFMAP_AW'(k_h_i) + L2_IFMAP_AW'(compute_cnt_i) - L2_IFMAP_AW'(1);
            end
        end
    end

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
                // Atomic initialization of memory pointer and counters
                current_addr <= start_addr;
                win_cnt      <= '0;
                ic_cnt       <= '0;
            end else begin
                // Increment address and local row counter on successful L2 read
                if (l2_ifmap_rd_en_o) begin
                    current_addr <= current_addr + 1'b1;
                    win_cnt      <= win_cnt + 1'b1;
                end

                // Reset row counter and increment channel counter on barrier release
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
        // Default assignments to prevent inferred latches
        state_d            = state_q;
        l2_ifmap_rd_en_o   = 1'b0;
        agu_switch_ready_o = 1'b0;
        agu_ifmap_done_o   = 1'b0;
        ic_fetch_done_o    = 1'b0;

        case (state_q)
            IDLE: begin
                if (start_pulse_i) state_d = FETCH_WIN;
            end

            FETCH_WIN: begin
                // Flow Control: Issue L2 read only if L1 Buffer can accept data
                if (!l1_ifmap_full_i) begin
                    l2_ifmap_rd_en_o = 1'b1;
                end

                // Boundary Condition: Check if the current IC window is complete
                if ((win_cnt == target_len - 1'b1) && !l1_ifmap_full_i) begin
                    ic_fetch_done_o = 1'b1; // Signal end of current IC

                    // Final Task Completion Check
                    if (!is_multi_ic_i || (ic_cnt == ic_num_i - 1'b1)) begin
                        agu_ifmap_done_o = 1'b1;
                        state_d          = IDLE;
                    end else begin
                        // Hit IC barrier, wait for Top FSM synchronization
                        state_d = WAIT_SWITCH;
                    end
                end
            end

            WAIT_SWITCH: begin
                // Signal to Top FSM that AGU is stalled at the IC boundary
                agu_switch_ready_o = 1'b1;

                // Transition back to FETCH once Top FSM pulses the release signal
                if (ctrl_switch_pulse_i) begin
                    state_d = FETCH_WIN;
                end
            end

            default: state_d = IDLE;
        endcase
    end

    // Continuous L2 Address Mapping
    assign l2_ifmap_addr_o = current_addr;

endmodule : csu_agu_ifmap
