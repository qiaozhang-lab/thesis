/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-18 19:54:43
 * @LastEditTime: 2026-03-23 11:31:51
 * @LastEditors: Qiao Zhang
 * @Description: L1 Bias Buffer.
 *               Latches 16x32-bit biases from L2 and feeds them to the
 *               Compute Array's Psum registers upon a preload pulse.
 * @FilePath: /thesis/hardware/rtl/memory/l1/l1_bias_buffer.sv
 */


`timescale 1ns/1ps
`include "def_memory.sv"

module l1_bias_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // L2 Read Interface
    input  logic                        l2_valid_i,
    input  logic [BANK_NUM_H*ACC_W-1:0] l2_data_i, // 512-bit

    // Control from CSU Top
    input  logic                        preload_pulse_i,

    // Output to Compute Array (bias_i)
    output logic                        bias_valid_o,
    output logic signed[ACC_W-1:0]      bias_data_o [BANK_NUM_H-1:0]
);

    logic signed [ACC_W-1:0] bias_reg [BANK_NUM_H-1:0];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int i = 0; i < BANK_NUM_H; i++) bias_reg[i] <= '0;
            bias_valid_o <= 1'b0;
        end else begin
            // Latch data from L2 when valid
            if (l2_valid_i) begin
                for (int i = 0; i < BANK_NUM_H; i++) begin
                    bias_reg[i] <= l2_data_i[i*ACC_W +: ACC_W];
                end
            end

            // Pass the preload pulse to the array
            bias_valid_o <= preload_pulse_i;
        end
    end

    // Continuously drive the array ports (Array latches on preload_pulse)
    assign bias_data_o = bias_reg;

endmodule : l1_bias_buffer
