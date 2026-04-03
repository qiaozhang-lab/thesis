/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:34:01
 * @LastEditTime: 2026-04-02 19:32:08
 * @LastEditors: Qiao Zhang
 * @Description: CSU Central Register File with Shadow-Bank Architecture.
 *
 *               --- Architectural Design: Shadow Buffering ---
 *               This module implements a "Dual-Bank" configuration system to support
 *               Decoupled Access-Execute (DAE).
 *               1. Pending Bank: CPU-accessible bank used to stage the NEXT task's
 *                  parameters while the hardware is busy.
 *               2. Active Bank: Hardware-locked bank that provides stable control
 *                  signals to the AGUs and Compute Core during execution.
 *               3. Atomic Latch: Upon task completion, the hardware pulses
 *                  'update_active_o' to promote the Pending Bank to the Active Bank.
 *
 *               --- Debugging & Monitoring ---
 *               Real-time hardware progress (Tile and IC counters) is aliased into
 *               the upper 16 bits of the configuration registers, allowing software
 *               to poll progress via a single 32-bit bus read.
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_regfile.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_csu.sv"

module csu_regfile (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. CPU Bus Interface (System Access Port)
    // ====================================================================
    input  logic                        cpu_we_i,
    // [Fix]: Increased to 7 bits to support addresses up to 0x54 (84 decimal)
    input  logic [6:0]                  cpu_addr_i,
    input  logic [31:0]                 cpu_wdata_i,
    output logic [31:0]                 cpu_rdata_o,

    // ====================================================================
    // 2. Hardware Feedback Interface (CSU Internal)
    // ====================================================================
    // Barrier signal: High when hardware is at a safe state to swap parameters
    input  logic                        task_switch_en_i,
    input  logic                        hw_busy_i,
    // Real-time telemetry from FSM/AGUs
    input  logic [15:0]                 hw_compute_cnt_i,
    input  logic [15:0]                 hw_tile_cnt_i,
    input  logic [15:0]                 hw_ic_cnt_i,
    // Interrupt strobes
    input  logic                        hw_tile_done_i,
    input  logic                        hw_layer_done_i,

    // ====================================================================
    // 3. Control & Parameter Dispatch
    // ====================================================================
    // Status pulse: Indicates the Active Bank has been refreshed
    output logic                        update_active_o,
    // Shadowed configuration struct for the entire accelerator
    output csu_cfg_t                    active_cfg_o
);

    // --- Internal Storage ---
    csu_cfg_t pending_regs;        // Staging area for the next task
    logic     update_pending_flag; // Software trigger to request a bank swap
    logic     tile_done_irq;       // Latch for Tile completion interrupt
    logic     layer_done_irq;      // Latch for Layer completion interrupt

    // --------------------------------------------------------------------
    // Write Path: Sequential Logic (CPU -> Pending Bank / IRQ Clear)
    // --------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            pending_regs        <= '0;
            update_pending_flag <= 1'b0;
            tile_done_irq       <= 1'b0;
            layer_done_irq      <= 1'b0;
        end else begin
            // Clear the trigger flag once the hardware acknowledges the update
            if (update_active_o) update_pending_flag <= 1'b0;

            // Set Interrupt latches upon hardware completion pulses
            if (hw_tile_done_i)  tile_done_irq  <= 1'b1;
            if (hw_layer_done_i) layer_done_irq <= 1'b1;

            if (cpu_we_i) begin
                case (cpu_addr_i)
                    7'h00: begin // [GLOBAL_CTRL]
                        pending_regs.gctrl  <= cpu_wdata_i[7:0];
                        update_pending_flag <= cpu_wdata_i[8];
                    end
                    7'h04: begin // [GLOBAL_STATUS / IRQ_CLEAR]
                        // Write-1-to-Clear (W1C) logic
                        if (cpu_wdata_i[1]) tile_done_irq  <= 1'b0;
                        if (cpu_wdata_i[2]) layer_done_irq <= 1'b0;
                    end
                    7'h08: {pending_regs.compute_num, pending_regs.tile_num} <= cpu_wdata_i;
                    7'h0C: pending_regs.ic_num   <= cpu_wdata_i[15:0];
                    7'h10: {pending_regs.col_mask[15:0], pending_regs.row_mask} <= cpu_wdata_i;
                    7'h14: begin // [BANK_CONFIG & MASK_EXT]
                        pending_regs.ifmap_sel       <= cpu_wdata_i[1:0];
                        pending_regs.ofmap_sel       <= cpu_wdata_i[3:2];
                        pending_regs.dma_sel         <= cpu_wdata_i[5:4];
                        pending_regs.bias_sel        <= cpu_wdata_i[6];
                        pending_regs.col_mask[22:16] <= cpu_wdata_i[30:24];
                    end
                    7'h20: pending_regs.ifmap_base      <= cpu_wdata_i;
                    7'h24: pending_regs.wgt_base        <= cpu_wdata_i;
                    7'h28: pending_regs.bias_base       <= cpu_wdata_i;
                    7'h30: {pending_regs.tile_h, pending_regs.tile_w, pending_regs.k_h, pending_regs.k_w} <= cpu_wdata_i;
                    7'h34: pending_regs.fc_len          <= cpu_wdata_i;
                    7'h3C: pending_regs.win_fetch_len   <= cpu_wdata_i;
                    // --- Level-2 Write-Back (DRAM) Parameters ---
                    7'h48: pending_regs.wb_ext_saddr    <= cpu_wdata_i;
                    7'h4C: pending_regs.wb_ext_istride  <= cpu_wdata_i;
                    7'h50: {pending_regs.activate_col, pending_regs.activate_row} <= cpu_wdata_i;
                    7'h54: pending_regs.wb_ext_lstride  <= cpu_wdata_i;
                    default: ;
                endcase
            end
        end
    end

    // --------------------------------------------------------------------
    // Read Path: Combinational Logic (Register Polling)
    // --------------------------------------------------------------------
    always_comb begin
        cpu_rdata_o = '0;
        case (cpu_addr_i)
            7'h00: cpu_rdata_o = {23'd0, update_pending_flag, pending_regs.gctrl};
            7'h04: cpu_rdata_o = {29'd0, layer_done_irq, tile_done_irq, hw_busy_i};
            // Counter Aliasing: [Upper 16: Hardware Progress | Lower 16: Task Total]
            7'h08: cpu_rdata_o = {hw_compute_cnt_i, pending_regs.tile_num};
            7'h0C: cpu_rdata_o = {hw_ic_cnt_i,   pending_regs.ic_num};
            7'h10: cpu_rdata_o = {pending_regs.col_mask[15:0], pending_regs.row_mask};
            7'h14: cpu_rdata_o = {1'b0, pending_regs.col_mask[22:16], 17'd0, pending_regs.bias_sel, pending_regs.dma_sel, pending_regs.ofmap_sel, pending_regs.ifmap_sel};
            7'h20: cpu_rdata_o = pending_regs.ifmap_base;
            7'h24: cpu_rdata_o = pending_regs.wgt_base;
            7'h28: cpu_rdata_o = pending_regs.bias_base;
            7'h30: cpu_rdata_o = {pending_regs.tile_h, pending_regs.tile_w, pending_regs.k_h, pending_regs.k_w};
            7'h34: cpu_rdata_o = pending_regs.fc_len;
            7'h3C: cpu_rdata_o = pending_regs.win_fetch_len;
            7'h48: cpu_rdata_o = pending_regs.wb_ext_saddr;
            7'h4C: cpu_rdata_o = pending_regs.wb_ext_istride;
            7'h50: cpu_rdata_o = {pending_regs.activate_col, pending_regs.activate_row};
            7'h54: cpu_rdata_o = pending_regs.wb_ext_lstride;
            // Standard Error Signature for illegal access
            default: cpu_rdata_o = 32'hDEADBEEF;
        endcase
    end

    // --------------------------------------------------------------------
    // Shadow Update Control: Atomic Latch Mechanism
    // --------------------------------------------------------------------
    // An update occurs if:
    // 1. Software has requested an update (update_pending_flag).
    // 2. Hardware isIDLE (!hw_busy_i)
    assign update_active_o = update_pending_flag && !hw_busy_i;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            active_cfg_o <= '0;
        end else if (update_active_o) begin
            // Synchronous update of the execution plane
            active_cfg_o <= pending_regs;
        end
    end

endmodule : csu_regfile
