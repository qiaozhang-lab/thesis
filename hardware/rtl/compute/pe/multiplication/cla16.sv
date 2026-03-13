/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-02 20:15:32
 * @LastEditTime: 2026-03-08 00:13:28
 * @LastEditors: Qiao Zhang
 * @Description: 16-bits Carry Lookahead Adder
 * @FilePath: /thesis/hardware/rtl/compute/systolic_PE/MAC/cla16.sv
 */

`timescale 1ns/1ps

module cla16(
    input   logic [15:0]    a16_i   ,
    input   logic [15:0]    b16_i   ,
    input   logic           c16_i   ,

    output  logic [15:0]    s16_o   ,
    output  logic           c16_o
);
    logic [3:0] propagation,generation;
    logic [4:0] carry;

    assign carry[0] = c16_i;
    generate
        for(genvar i=0;i<4;i++) begin

            cla4 u_cla4(

                .a_i (a16_i[i*4 +: 4]),
                .b_i (b16_i[i*4 +: 4]),
                .c_i (carry[i]),

                .s_o (s16_o[i*4 +: 4]),
                .c_o (),

                .p_o (propagation[i]),
                .g_o (generation[i])
            );

        end
    endgenerate


    assign carry[1] = generation[0] | (propagation[0] & carry[0]);

    assign carry[2] = generation[1] |
                 (propagation[1] & generation[0]) |
                 (propagation[1] & propagation[0] & carry[0]);

    assign carry[3] = generation[2] |
                 (propagation[2] & generation[1]) |
                 (propagation[2] & propagation[1] & generation[0]) |
                 (propagation[2] & propagation[1] & propagation[0] & carry[0]);

    assign carry[4] = generation[3] |
                 (propagation[3] & generation[2]) |
                 (propagation[3] & propagation[2] & generation[1]) |
                 (propagation[3] & propagation[2] & propagation[1] & generation[0]) |
                 (propagation[3] & propagation[2] & propagation[1] & propagation[0] & carry[0]);

    assign c16_o = carry[4];
endmodule : cla16
