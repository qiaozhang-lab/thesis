/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-11 21:42:50
 * @LastEditTime: 2026-03-29 16:54:03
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

            // Calculate static delay depth for column j
            localparam int DELAY_DEPTH = ARRAY_W - 1 - j;

            if (DELAY_DEPTH == 0) begin : gen_no_delay
                // Last column (j = 15): Needs 0 delay, direct pass-through
                assign dout_data_o[j] = din_data_i[j];

                // Since all columns are perfectly aligned at the output,
                // we only need a single global valid signal derived from any column.
                // We use the last column's valid as the global output valid.
                assign dout_valid_o   = din_valid_i[j];
            end
            else begin : gen_shift_registers
                // Create Shift Register Arrays for data and valid signals
                logic signed [DATA_W-1:0]                   sr_data  [DELAY_DEPTH];
                logic        [DELAY_DEPTH-1:0]              sr_valid ;

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin : shift_logic
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < DELAY_DEPTH; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else begin
                        // Stage 0 connects to the input
                        sr_data[0]  <= din_data_i[j];
                        sr_valid[0] <= din_valid_i[j];

                        // Shift data down the chain
                        for (int k = 1; k < DELAY_DEPTH; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end
                end : shift_logic

                // The output of this column is the tail of the shift register
                assign dout_data_o[j] = sr_data[DELAY_DEPTH-1];
            end
        end
    endgenerate

endmodule : deskew_fifo
