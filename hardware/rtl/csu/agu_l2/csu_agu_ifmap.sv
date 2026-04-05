/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:35:03
 * @LastEditTime: 2026-04-05 16:59:06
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

    // -------------------------------------------------------------------------
    // 1. Task Configuration (Shadow Registers)
    // -------------------------------------------------------------------------
    input  logic                        start_pulse_i,     // Global trigger to start the tile fetch
    input  logic [L2_IFMAP_AW-1:0]      ifmap_base_addr_i, // Base address in L2 SRAM
    input  logic [WORD_W-1:0]           fc_len_i,          // Data length for Fully Connected mode
    input  logic                        fc_mode_i,         // 1: FC Mode, 0: CONV Mode
    input  logic [BYTE_W-1:0]           k_h_i,             // Kernel Height (rows per window)
    input  logic [HALFWORD_W-1:0]       ic_num_i,          // Number of Input Channels (IC)
    input  logic                        is_multi_ic_i,     // 1: 3D Conv (Barrier enabled), 0: 2D Conv/FC

    // -------------------------------------------------------------------------
    // 2. Synchronization & Flow Control
    // -------------------------------------------------------------------------
    input  logic                        l1_ifmap_almost_full_i, // Backpressure from L1 FIFO
    input  logic                        ctrl_switch_pulse_i,    // Release signal for IC barrier
    output logic                        agu_switch_ready_o,     // AGU is stalled at IC barrier
    output logic                        ic_fetch_done_o,        // Pulse: Current IC window finished
    output logic                        agu_ifmap_done_o,       // Pulse: Entire tile fetch finished
    input  logic [HALFWORD_W-1:0]       compute_cnt_i,          // Current compute iteration index

    // -------------------------------------------------------------------------
    // 3. L2 Interface (Source)
    // -------------------------------------------------------------------------
    output logic                        l2_ifmap_rd_en_o,
    output logic [L2_IFMAP_AW-1:0]      l2_ifmap_addr_o
);

    // FSM State Definition
    typedef enum logic [1:0] {
        ST_IDLE        = 2'd0, // Awaiting start_pulse
        ST_FETCH_WIN   = 2'd1, // Streaming rows for the current window/IC
        ST_WAIT_SWITCH = 2'd2  // Barrier: Waiting for IC synchronization
    } agu_state_t;

    agu_state_t              state_q, state_d;

    // Internal Counters and Address Tracking
    logic [WORD_W-1:0]       win_cnt;      // Rows fetched within the current window/IC
    logic [WORD_W-1:0]       target_len;   // Total rows to fetch in current state
    logic [HALFWORD_W-1:0]   ic_cnt;       // Count of completed Input Channels
    logic [L2_IFMAP_AW-1:0]  current_addr; // Active L2 read pointer
    logic [L2_IFMAP_AW-1:0]  start_addr;   // Dynamic start address for the current task

    // -------------------------------------------------------------------------
    // Addressing & Length Calculation
    // -------------------------------------------------------------------------
    always_comb begin : calc_fetch_params
        if (fc_mode_i) begin
            // Fully Connected: Stream entire buffer linearly
            target_len = fc_len_i;
            start_addr = ifmap_base_addr_i;
        end else if (is_multi_ic_i) begin
            // 3D Convolution: Fetch one kernel height per channel
            target_len = WORD_W'(k_h_i);
            start_addr = ifmap_base_addr_i;
        end else begin
            // 2D Convolution (Single-IC Backtracking)
            if (compute_cnt_i == 0) begin
                // First window: Fetch full kernel height
                target_len = WORD_W'(k_h_i);
                start_addr = ifmap_base_addr_i;
            end else begin
                // Subsequent windows: Only fetch 1 new row to slide the window
                target_len = 1;
                // Calculate next row address: base + height + offset - 1
                start_addr = ifmap_base_addr_i + L2_IFMAP_AW'(k_h_i) +
                             L2_IFMAP_AW'(compute_cnt_i) - L2_IFMAP_AW'(1);
            end
        end
    end

    // -------------------------------------------------------------------------
    // Sequential Control Logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : seq_logic
        if (!rst_async_n_i) begin
            state_q      <= ST_IDLE;
            win_cnt      <= '0;
            ic_cnt       <= '0;
            current_addr <= '0;
        end else begin
            state_q <= state_d;

            if (start_pulse_i) begin
                // Atomic initialization of task counters
                current_addr <= start_addr;
                win_cnt      <= '0;
                ic_cnt       <= '0;
            end else begin
                // Advance address and counter on successful read enable
                if (l2_ifmap_rd_en_o) begin
                    current_addr <= current_addr + 1'b1;
                    win_cnt      <= win_cnt + 1'b1;
                end

                // Handle IC Barrier Release
                if (state_q == ST_WAIT_SWITCH && ctrl_switch_pulse_i) begin
                    win_cnt <= '0;
                    ic_cnt  <= ic_cnt + 1'b1;
                    // Note: current_addr is preserved for the next IC start
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // FSM Control Logic
    // -------------------------------------------------------------------------
    always_comb begin : fsm_comb
        state_d            = state_q;
        l2_ifmap_rd_en_o   = 1'b0;
        agu_switch_ready_o = 1'b0;
        agu_ifmap_done_o   = 1'b0;
        ic_fetch_done_o    = 1'b0;

        case (state_q)
            ST_IDLE: begin
                if (start_pulse_i) state_d = ST_FETCH_WIN;
            end

            ST_FETCH_WIN: begin
                // Flow Control: Issue read only if L1 is not full
                if (!l1_ifmap_almost_full_i) begin
                    l2_ifmap_rd_en_o = 1'b1;
                end

                // Window Completion Logic
                if ((win_cnt == target_len - 1'b1) && !l1_ifmap_almost_full_i) begin
                    ic_fetch_done_o = 1'b1;

                    // Check for total tile completion
                    if (!is_multi_ic_i || (ic_cnt == ic_num_i - 1'b1)) begin
                        agu_ifmap_done_o = 1'b1;
                        state_d          = ST_IDLE;
                    end else begin
                        // Hit IC barrier, synchronize with Top FSM
                        state_d = ST_WAIT_SWITCH;
                    end
                end
            end

            ST_WAIT_SWITCH: begin
                // Signal stall status to the Top FSM
                agu_switch_ready_o = 1'b1;

                // Resume fetching upon barrier release
                if (ctrl_switch_pulse_i) begin
                    state_d = ST_FETCH_WIN;
                end
            end

            default: state_d = ST_IDLE;
        endcase
    end

    // Output L2 Address
    assign l2_ifmap_addr_o = current_addr;

endmodule : csu_agu_ifmap
