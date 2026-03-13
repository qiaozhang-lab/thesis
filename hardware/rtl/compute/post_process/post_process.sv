/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-09 07:42:11
 * @LastEditTime: 2026-03-09 22:24:44
 * @LastEditors: Qiao Zhang
 * @Description: Post process: include ReLU activate unit and Scale unit
    Instance: relu.sv   and     scale.sv
 * @FilePath: /thesis/hardware/rtl/compute/systolic_pe/post_process/post_process.sv
 */

`timescale 1ns/1ps
`include "def.sv"

module post_process (
    input   logic   [ACC_WIDTH-1:0]     acc_raw_i   ,
    input   logic                       has_relu_i  ,
    input   logic                       has_scale_i ,
    input   logic   [INT_WIDTH-1:0]     shift_num_i ,
    output  logic   [INT_WIDTH-1:0]     quant_o
);
    logic   [ACC_WIDTH-1:0]     relu_result ;

    relu    u_relu(
        .acc_raw_i  (acc_raw_i) ,
        .has_relu_i (has_relu_i),
        .activate_o (relu_result)
    );

    scale   u_scale(
        .data_i     (relu_result)   ,
        .has_scale_i(has_scale_i)   ,
        .shift_num_i(shift_num_i)   ,
        .quant_o    (quant_o)
    );
endmodule : post_process
