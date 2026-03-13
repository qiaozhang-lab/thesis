/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 18:46:07
 * @LastEditTime: 2026-03-10 21:36:19
 * @LastEditors: Qiao Zhang
 * @Description: 8-bits times 8-bits multiplier => 16-bits result,
    which will instance the booth_encoder.sv, wallace_tree.sv, cla16.sv
 * @FilePath: /thesis/hardware/rtl/compute/pe/multiplication/multiplier.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module multiplier #(
   parameter   int   A_W   =     8,
   parameter   int   B_W   =     8,
   parameter   int   SUM_W =  A_W + B_W
)(
   input logic signed [A_W-1:0]         multiplier_i         ,
   input logic signed [B_W-1:0]         multiplicand_i       ,

   output logic signed [SUM_W-1:0]      product_o
);
   // mid-signal definitions
   BoothCodeType_t   [3:0]    booth_code  ;
   logic    [SUM_W-1:0]       sum_row     ;
   logic    [SUM_W-1:0]       carry_row   ;


   // ===============================================================================
   //       Sub-Module Instance
   // ===============================================================================
   booth_encoder u_booth_encoder(
      .data_i        (multiplier_i)   ,
      .booth_code_o  (booth_code)
   );

   wallace_tree u_wallace_tree(
      .booth_code_i  (booth_code)      ,
      .multiplicand_i(multiplicand_i)  ,
      .carry_row_o   (carry_row)       ,
      .sum_row_o     (sum_row)
   );

   cla16    u_cla(
      .a16_i         (sum_row)         ,
      .b16_i         (carry_row)       ,
      .c16_i         (1'b0)                ,
      .s16_o         (product_o)       ,
      .c16_o         ()
   );
endmodule
