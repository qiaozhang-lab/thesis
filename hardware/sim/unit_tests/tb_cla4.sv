/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-07 23:32:53
 * @LastEditTime: 2026-03-07 23:41:41
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for cla4.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_cla4.sv
 */

`timescale  1ns / 1ps

module tb_cla4;

// cla4 Parameters
parameter PERIOD  = 10;


// cla4 Inputs
logic [3:0]     a_i                  = 0 ;
logic [3:0]     b_i                  = 0 ;
logic           c_i                  = 0 ;

// cla4 Outputs
logic [3:0]     s_o                  ;
logic           c_o                  ;
logic           p_o                  ;
logic           g_o                  ;


cla4  u_cla4 (
    .a_i     ( a_i ),
    .b_i     ( b_i ),
    .c_i     ( c_i ),

    .s_o     ( s_o ),
    .c_o     ( c_o ),
    .p_o     ( p_o ),
    .g_o     ( g_o )
);

initial
begin
    #PERIOD;
    a_i = 4'b0110;
    b_i = 4'b1001;
    c_i = 1'b1;

    $display("=======================================");
    $display("Start Simulation Test");
    $display("=======================================");

    #PERIOD ;
    $display("Input a = %b, Input b = %b, Input carry in = %b", a_i, b_i, c_i);
    $display("Output Sum = %b, Carry Out = %b", s_o, c_o);
    $display("Output propagation = %b, Output generation = %b", p_o, g_o);
    $finish;
end

endmodule
