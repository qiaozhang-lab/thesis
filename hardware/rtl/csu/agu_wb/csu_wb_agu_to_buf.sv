/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:17:16
 * @LastEditTime: 2026-04-05 17:14:34
 * @LastEditors: Qiao Zhang
 * @Description: Level-1 Write-Back Address Generation Unit (WB-AGU).
 *        Normalizes systolic array drain sequences into spatial L2 buffer rows.
 * @FilePath: /thesis/hardware/rtl/csu/agu_wb/csu_wb_agu_to_buf.sv
 */

 `timescale 1ns/1ps
 `include "def_basic.sv"
 `include "def_memory.sv"

 module csu_wb_agu_to_buf (
     input  logic                        clk_i,
     input  logic                        rst_async_n_i,

     // -------------------------------------------------------------------------
     // 1. Task Configuration (Shadow Registers)
     // -------------------------------------------------------------------------
     input  logic                        start_pulse_i, // Synchronous trigger to enter write-back mode
     input  logic [3:0]                  tile_h_i,      // Number of valid rows in current tile (1-16)

     // -------------------------------------------------------------------------
     // 2. Compute Core Handshake (Slave Input)
     // -------------------------------------------------------------------------
     input  logic                        final_valid_i, // Data strobe from Deskew FIFO indicating row ready

     // -------------------------------------------------------------------------
     // 3. Buffer Interface (Destination)
     // -------------------------------------------------------------------------
     output logic                        buf_wr_en_o,   // Write enable for 16x16 OFMap Scratchpad
     output logic [3:0]                  buf_addr_o,    // Descending row address pointer

     // -------------------------------------------------------------------------
     // 4. Status Feedback (To CSU Sync FSM)
     // -------------------------------------------------------------------------
     output logic                        agu_buf_done_o // Pulse: 16x16 buffer has been fully populated
 );

     // Internal tracking registers
     logic [3:0] row_cnt;      // Tracks the number of successfully committed rows
     logic [3:0] current_addr; // The active decremental address pointer

     // -------------------------------------------------------------------------
     // Addressing Logic & Counter Management
     // -------------------------------------------------------------------------
     /**
      * Operational Logic:
      * The systolic array hardware always drains a full 16-row block. To restore
      * spatial order, the first drained row (temporally Row 15) must be stored
      * at Address 15, and the final drained row (temporally Row 0) at Address 0.
      */
     always_ff @(posedge clk_i or negedge rst_async_n_i) begin : addr_generation
         if (!rst_async_n_i) begin
             row_cnt      <= '0;
             current_addr <= '0;
         end else if (start_pulse_i) begin
             // Atomic Parameter Latching:
             // The hardware array always drains 16 rows. We start at 15 regardless
             // of tile_h_i to maintain strict systolic alignment.
             current_addr <= 4'd15;
             row_cnt      <= '0;
         end else if (final_valid_i) begin
             // Move pointer towards the top of the buffer (spatial restoration)
             current_addr <= current_addr - 4'd1;
             row_cnt      <= row_cnt + 4'd1;
         end
     end

     // -------------------------------------------------------------------------
     // Output Generation
     // -------------------------------------------------------------------------
     // Zero-overhead strobe following
     assign buf_wr_en_o    = final_valid_i;
     assign buf_addr_o     = current_addr;

     /**
      * Terminal Condition:
      * We must wait for exactly 16 valid pulses before asserting 'done'.
      * This prevents premature Ping-Pong buffer switching if the tile is small.
      */
     assign agu_buf_done_o = (final_valid_i && (row_cnt == 4'd15));

 endmodule : csu_wb_agu_to_buf
