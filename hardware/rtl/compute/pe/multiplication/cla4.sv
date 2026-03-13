/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-07 22:27:13
 * @LastEditTime: 2026-03-07 23:46:43
 * @LastEditors: Qiao Zhang
 * @Description: 4-bits Carry Lookahead Adder
 * @FilePath: /thesis/hardware/rtl/compute/systolic_PE/MAC/cla4.sv
 */

`timescale 1ns/1ps
module cla4(
    input   logic [3:0]     a_i     ,
    input   logic [3:0]     b_i     ,
    input   logic           c_i     ,

    output  logic [3:0]     s_o     ,
    output  logic           c_o     ,
    output  logic           p_o     ,
    output  logic           g_o
);

    logic [3:0] propagation;
    logic [3:0] generation;

    logic [4:0] carry;

    assign carry[0] = c_i;

    assign propagation = a_i ^ b_i;
    assign generation  = a_i & b_i;

    assign carry[1] = generation[0] | (propagation[0] & carry[0]);
    assign carry[2] = generation[1] | (propagation[1] & generation[0]) | (propagation[1] & propagation[0] & carry[0]);
    assign carry[3] = generation[2] | (propagation[2] & generation[1]) | (propagation[2] & propagation[1] & generation[0]) | (propagation[2] & propagation[1] & propagation[0] & carry[0]);
    assign carry[4] = generation[3] | (propagation[3] & generation[2]) | (propagation[3] & propagation[2] & generation[1]) |
                  (propagation[3] & propagation[2] & propagation[1] & generation[0]) |
                  (propagation[3] & propagation[2] & propagation[1] & propagation[0] & carry[0]);
    assign s_o = propagation ^ carry[3:0]   ;
    assign c_o = carry[4]                   ;

    assign p_o = &propagation;

    assign g_o = generation[3] |
                    (propagation[3] & generation[2]) |
                    (propagation[3] & propagation[2] & generation[1]) |
                    (propagation[3] & propagation[2] & propagation[1] & generation[0]);

endmodule : cla4
