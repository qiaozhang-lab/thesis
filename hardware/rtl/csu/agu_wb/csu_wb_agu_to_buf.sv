/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:17:16
 * @LastEditTime: 2026-04-02 10:01:49
 * @LastEditors: Qiao Zhang
 * @Description: Level-1 Write-Back Address Generation Unit (WB-AGU).
 *
 *               --- Architectural Context ---
 *               This module bridges the gap between the Compute Core (Deskew FIFO)
 *               and the L2 OFMap Buffer. It acts as a specialized slave-mode
 *               controller responsible for "normalizing" the output data.
 *
 *               --- Spatial Order Restoration ---
 *               The Systolic Array drains results in reverse-sequential order
 *               (e.g., Row 15 is drained first, Row 0 is drained last).
 *               This AGU restores the standard forward-order (Row 0 -> N)
 *               by utilizing descending address logic:
 *               1. Initial Address = Tile_Height - 1.
 *               2. Address decrements for every valid row received.
 *               3. Result: The first row drained (Row 15) is stored at the
 *                  bottom of the buffer, while the last row (Row 0) is stored at Base 0.
 *
 *               --- Zero-Overhead Execution ---
 *               Operates as a strobe-follower. It directly translates 'final_valid_i'
 *               pulses into buffer write transactions with zero pipeline latency.
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_wb_agu_to_buf.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_wb_agu_to_buf (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Task Configuration (From CSU Shadow Registers)
    // ====================================================================
    // Synchronous trigger pulse to latch parameters and enter write-back mode
    input  logic                        start_pulse_i,
    // Actual number of valid rows in the current tile (Range: 1 to 16)
    input  logic [3:0]                  tile_h_i,

    // ====================================================================
    // 2. Compute Core Handshake (Slave Input)
    // ====================================================================
    // Data strobe from the Compute Core (Deskew FIFO) indicating a row is ready
    input  logic                        final_valid_i,

    // ====================================================================
    // 3. Buffer Interface (Destination Port)
    // ====================================================================
    // Synchronous write enable for the 16x16 OFMap Scratchpad
    output logic                        buf_wr_en_o,
    // 4-bit descending row address (index 0 to 15)
    output logic [3:0]                  buf_addr_o,

    // ====================================================================
    // 4. Status Feedback (To CSU Sync FSM)
    // ====================================================================
    // Status pulse indicating the local 16x16 buffer has been fully populated
    output logic                        agu_buf_done_o
);

    // Internal tracking registers
    logic [3:0] row_cnt;      // Tracks the number of rows successfully committed
    logic [3:0] current_addr; // The active decremental address pointer

    // --------------------------------------------------------------------
    // Addressing Logic & Counter Management (Sequential)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            row_cnt      <= '0;
            current_addr <= '0;
        end else if (start_pulse_i) begin
            // --- Atomic Parameter Latching ---
            // 【Bug Fix】: 硬件阵列永远排液 16 行，必须从 15 开始倒序，无视 tile_h_i
            current_addr <= 4'd15;
            row_cnt      <= '0;
        end else if (final_valid_i) begin
            current_addr <= current_addr - 4'd1;
            row_cnt      <= row_cnt + 4'd1;
        end
    end

    // --------------------------------------------------------------------
    // Output Combinational Logic
    // --------------------------------------------------------------------
    assign buf_wr_en_o    = final_valid_i;
    assign buf_addr_o     = current_addr;

    // Terminal Condition: Assert 'done' when the final valid row is captured
    // 【Bug Fix】: 必须严格等待满 16 个有效脉冲，否则会引发 Ping-Pong 提前翻转
    assign agu_buf_done_o = (final_valid_i && (row_cnt == 4'd15));

endmodule : csu_wb_agu_to_buf
