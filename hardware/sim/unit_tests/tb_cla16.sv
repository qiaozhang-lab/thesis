/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 00:16:51
 * @LastEditTime: 2026-03-08 00:41:36
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for cla16.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_cla16.sv
 */
`timescale  1ns / 1ps

module tb_cla16;

// cla16 Parameters
parameter PERIOD  = 10;


// cla16 Inputs
logic [15:0]    a16_i                = 0 ;
logic [15:0]    b16_i                = 0 ;
logic           c16_i                = 0 ;

// cla16 Outputs
logic [15:0]    s16_o                ;
logic           c16_o                ;


cla16  u_cla16 (
    .a16_i   ( a16_i ),
    .b16_i   ( b16_i ),
    .c16_i   ( c16_i ),

    .s16_o   ( s16_o ),
    .c16_o   ( c16_o )
);

initial
begin
    #PERIOD;
    a16_i = 16'hf0f0;
    b16_i = 16'h0f0e;
    c16_i = 1'b1;

    $display("=======================================");
    $display("Start Simulation Test");
    $display("=======================================");

    #PERIOD ;
    $display("Input a = %h, Input b = %h, Input carry in = %b", a16_i, b16_i, c16_i);
    $display("Output Sum = %h, Carry Out = %b", s16_o, c16_o);
    $finish;
end

endmodule
