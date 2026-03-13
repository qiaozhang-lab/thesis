/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 19:06:04
 * @LastEditTime: 2026-03-10 21:38:44
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for multiplier.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_multiplier.sv
 */

`include "def_compute.sv"

`timescale  1ns / 1ps

module tb_multiplier;

    // multiplier Parameters
    parameter PERIOD = 10       ;
    parameter A_W    = 8        ;
    parameter B_W    = 8        ;
    parameter SUM_W  = A_W + B_W;

    // multiplier Inputs
    logic signed [A_W-1:0]         multiplier_i = 0 ;
    logic signed [B_W-1:0]         multiplicand_i = 0 ;

    // multiplier Outputs
    logic signed [SUM_W-1:0]      product_o     ;

    multiplier #(
        .A_W   ( A_W   ),
        .B_W   ( B_W   ),
        .SUM_W ( SUM_W ))
     u_multiplier (
        .multiplier_i    ( multiplier_i     ),
        .multiplicand_i  ( multiplicand_i   ),

        .product_o       ( product_o         )
    );

    logic   [SUM_W-1:0]     golden;

    initial
    begin
        $display("=======================================");
        $display("Start Automated Random Test");
        $display("=======================================");

        repeat(10000) begin
            multiplicand_i = $random;
            multiplier_i   = $random;

            #1;

            golden = signed'(multiplicand_i)*signed'(multiplier_i);

            if(product_o !== golden) begin
                $display("\n================ ERROR ================");
                $display("multiplicand = %0d (8'b%0b)", $signed(multiplicand_i), multiplicand_i);
                $display("multiplier   = %0d (8'b%0b)", $signed(multiplier_i), multiplier_i);
                $display("golden       = %0d", golden);
                $display("dut          = %0d", product_o);
                $display("=======================================\n");

                $fatal(1, "Test Failed!"); // 遇到错误立刻停止仿真
            end
        end

        $display("\n[SUCCESS] All 10,000 random tests passed flawlessly!\n");
        $finish;
    end

endmodule
