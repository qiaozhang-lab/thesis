/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-02 20:15:32
 * @LastEditTime: 2026-04-13 10:53:31
 * @LastEditors: Qiao Zhang
 * @Description: Booth Encoder
 * @FilePath: /thesis/hardware/rtl/compute/pe/multiplication/booth_encoder.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"


module booth_encoder(
    input   logic [7:0]                 data_i      ,
    output  BoothCodeType_t [3:0]       booth_code_o
);

    // A SRAM Bank for Storing the Mapping Relationship between Source Code and Booth Code
    localparam BoothCodeType_t maps [8] = '{
        Times0,
        Times1,
        Times1,
        Times2,
        TimesNeg2,
        TimesNeg1,
        TimesNeg1,
        Times0
    };

    always_comb begin : booth_code_process
        booth_code_o[3] = maps[data_i[7:5]];
        booth_code_o[2] = maps[data_i[5:3]];
        booth_code_o[1] = maps[data_i[3:1]];
        booth_code_o[0] = maps[{data_i[1:0], 1'b0}];// lsb isn't enough for 3-bits, thus pad-zero
    end : booth_code_process

endmodule : booth_encoder
