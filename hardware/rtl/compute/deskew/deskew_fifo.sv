/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-11 21:42:50
 * @LastEditTime: 2026-04-13 14:32:13
 * @LastEditors: Qiao Zhang
 * @Description: De-skew FIFOs for writeback alignment compensation
 *               which are located at the bottom of the systolic arrays.
 *               Implements D_j = N - 1 - j using Shift Register Chains.
 * @FilePath: /thesis/hardware/rtl/compute/deskew/deskew_fifo.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module deskew_fifo #(
    parameter int ARRAY_W = 16, // Number of columns (N)
    parameter int DATA_W  = 32   // Output data width (INT32 after ACC)
) (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // --------------------------------------------------------
    // Skewed Inputs from Systolic Array Bottom (Wavefront)
    // --------------------------------------------------------
    input  logic                        din_valid_i [ARRAY_W],
    input  logic signed [DATA_W-1:0]    din_data_i  [ARRAY_W],

    // --------------------------------------------------------
    // Aligned Dense Vector Output (To Pooling Engine / L2 SRAM)
    // --------------------------------------------------------
    output logic                        dout_valid_o,
    output logic signed [DATA_W-1:0]    dout_data_o [ARRAY_W]
);

    // ====================================================================
    // 1. Shift Register Generation based on D_j = N - 1 - j
    // ====================================================================
    genvar j;
    generate
        for (j = 0; j < ARRAY_W; j++) begin : gen_deskew_lanes

            if (j == ARRAY_W - 1) begin : gen_no_delay
                // =========================================================
                // Final Column (j = ARRAY_W-1): Zero Delay Path
                // =========================================================
                // The rightmost column requires no deskew delay and simply
                // passes through the input signals directly to the output.
                assign dout_data_o[j] = din_data_i[j];
                assign dout_valid_o   = din_valid_i[j];
            end
            else begin : gen_shift_registers
                // =========================================================
                // Deskew Delay Generation (Columns 0 through ARRAY_W-2)
                // =========================================================
                // The DELAY_DEPTH calculation is placed inside the 'else'
                // block to ensure that Design Compiler does not attempt to
                // evaluate it for j = ARRAY_W-1, which would result in a
                // parameter value of zero and cause elaboration errors.
                localparam int DELAY_DEPTH = (j == ARRAY_W - 1) ? 1 : (ARRAY_W - 1 - j);

                // ---------------------------------------------------------
                // Shift Register Storage Arrays
                // ---------------------------------------------------------
                // Each column implements a shift register chain to deskew
                // the input data and valid signals.
                logic signed [DATA_W-1:0] sr_data  [DELAY_DEPTH];  // Data shift chain
                logic                     sr_valid [DELAY_DEPTH];  // Valid shift chain

                // ---------------------------------------------------------
                // Shift Register Logic (Asynchronous Reset)
                // ---------------------------------------------------------
                always_ff @(posedge clk_i or negedge rst_async_n_i) begin : shift_logic
                    if (!rst_async_n_i) begin
                        // Reset all shift register stages to zero
                        for (int k = 0; k < DELAY_DEPTH; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else begin
                        // Stage 0 samples the incoming data from this column
                        sr_data[0]  <= din_data_i[j];
                        sr_valid[0] <= din_valid_i[j];

                        // Propagate data through subsequent stages
                        for (int k = 1; k < DELAY_DEPTH; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end
                end : shift_logic

                // ---------------------------------------------------------
                // Column Output Assignment
                // ---------------------------------------------------------
                // The deskewed output for this column is taken from the
                // final stage of the shift register chain.
                assign dout_data_o[j] = sr_data[DELAY_DEPTH-1];
            end
        end
    endgenerate

endmodule : deskew_fifo
