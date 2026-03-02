/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-02 20:15:32
 * @LastEditTime: 2026-03-02 23:17:19
 * @LastEditors: Qiao Zhang
 * @Description: Booth Encoder
 * @FilePath: /thesis/hardware/rtl/compute/systolic_PE/MAC/booth_encoder.sv
 */

`timescale 1ns/1ps
`include "definitions.sv"


module booth_encoder #(
    parameter int BIT_WIDTH = 8
)(
    input logic [BIT_WIDTH-1 : 0]   data_i  ,
);


endmodule : booth_encoder
