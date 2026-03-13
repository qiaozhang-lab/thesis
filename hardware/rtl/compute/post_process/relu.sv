/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 14:46:26
 * @LastEditTime: 2026-03-08 16:01:43
 * @LastEditors: Qiao Zhang
 * @Description: ReLU activate function
 * @FilePath: /thesis/hardware/rtl/compute/systolic_PE/post_process/relu.sv
 */

`timescale 1ns/1ps

module relu #(
    parameter   int ACC_WIDTH    = 32
) (
    input   logic[ACC_WIDTH-1:0]    acc_raw_i   ,
    input   logic                   has_relu_i  ,
    output  logic[ACC_WIDTH-1:0]    activate_o
);
    // if has relu AND acc_raw_i[msb] == 1, thus activate output => 0
    assign activate_o = (has_relu_i) ? (acc_raw_i[ACC_WIDTH-1] ? 0 : acc_raw_i) : acc_raw_i;
endmodule : relu
