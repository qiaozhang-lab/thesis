/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-06 22:33:15
 * @LastEditTime: 2026-03-06 23:11:47
 * @LastEditors: Qiao Zhang
 * @Description: Full Adder: Input(A, B, Cin); Output(Sum, Cout)
 * @FilePath: /thesis/hardware/rtl/compute/systolic_PE/MAC/full_adder.sv
 */

`timescale 1ns/1ps

module full_adder(
    input   logic   a_i     ,
    input   logic   b_i     ,
    input   logic   c_i     ,
    output  logic   s_o     ,
    output  logic   c_o
);

    assign s_o = a_i ^ b_i ^ c_i ;
    assign c_o = (a_i & b_i) || (a_i & c_i) || (b_i & c_i);
endmodule
