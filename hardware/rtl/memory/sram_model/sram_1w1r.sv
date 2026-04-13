/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-13 11:21:26
 * @LastEditTime: 2026-04-13 11:33:50
 * @LastEditors: Qiao Zhang
 * @Description: Behavioral SRAM model for memory IP integration and RTL simulation
 * @FilePath: /thesis/hardware/rtl/memory/sram_model/sram_1w1r.sv
 */

`timescale 1ns/1ps

module sram_1w1r #(
    parameter int DATA_W = 8,        // Data bus width in bits
    parameter int DEPTH  = 1024,     // Memory depth (number of entries)
    parameter int ADDR_W = 10        // Address bus width in bits
)(
    input  logic              clk_i,     // System clock (positive edge triggered)

    // =================================================================
    // Write Port Interface
    // =================================================================
    input  logic              we_i,      // Write enable (active high)
    input  logic [ADDR_W-1:0] waddr_i,   // Write address
    input  logic [DATA_W-1:0] wdata_i,   // Write data input

    // =================================================================
    // Read Port Interface
    // =================================================================
    input  logic [ADDR_W-1:0] raddr_i,   // Read address
    output logic [DATA_W-1:0] rdata_o    // Read data output (asynchronous)
);

    // =====================================================================
    // Synthesis Control Directives
    // =====================================================================
    // The following pragmas instruct Design Compiler (DC) to treat this
    // module as a black box during synthesis, preventing inference of
    // behavioral memory arrays. Instead, the actual SRAM macro/IP will be
    // instantiated in the physical implementation flow.
    //
    // Simulation tools (VCS, ModelSim, QuestaSim, etc.) ignore these
    // pragmas and will faithfully execute the behavioral model defined
    // below, enabling functional verification without requiring the
    // actual memory IP.
    // =====================================================================
    // synopsys translate_off

    // =================================================================
    // Behavioral Memory Array (Simulation Only)
    // =================================================================
    logic [DATA_W-1:0] mem [DEPTH];

    // -----------------------------------------------------------------
    // Synchronous Write Operation
    // -----------------------------------------------------------------
    // Data is written to the memory array on the rising edge of the
    // clock when write enable is asserted.
    always_ff @(posedge clk_i) begin
        if (we_i) begin
            mem[waddr_i] <= wdata_i;
        end
    end

    // -----------------------------------------------------------------
    // Asynchronous Read Operation
    // -----------------------------------------------------------------
    // Read data is continuously available at the output port. When
    // combined with an external flip-flop stage, this effectively
    // provides a single-cycle read latency typical of synchronous
    // SRAM macros.
    assign rdata_o = mem[raddr_i];

// synopsys translate_on

endmodule : sram_1w1r
