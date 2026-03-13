/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-03 18:43:43
 * @LastEditTime: 2026-03-10 21:38:33
 * @LastEditors: Qiao Zhang
 * @Description: Testbench for booth_encoder.sv
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_booth_encoder.sv
 */
`timescale  1ns / 1ps
`include "def_compute.sv"

module tb_booth_encoder;

// booth_encoder Parameters
parameter PERIOD  = 10;


// booth_encoder Inputs
logic [7:0]             data_i       ;

// booth_encoder Outputs
BoothCodeType_t [3:0]   booth_code_o ;

booth_encoder  u_booth_encoder (
    .data_i        (data_i         ),

    .booth_code_o  (booth_code_o   )
);

initial
begin
    #PERIOD;
    data_i = 8'b0111_1110;

    #PERIOD;
    $display("Input 8-bit data is %b,\nOutput Booth Code is:\nbooth_code[0]=%s\nbooth_code[1]=%s\nbooth_code[2]=%s\nbooth_code[3]=%s\n",data_i, booth_code_o[0].name, booth_code_o[1].name, booth_code_o[2].name, booth_code_o[3].name);
    $finish;
end

endmodule : tb_booth_encoder
