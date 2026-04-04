/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 16:05:51
 * @LastEditTime: 2026-04-04 21:21:22
 * @LastEditors: Qiao Zhang
 * @Description: Scale/shift the raw data, make it fit the INT8
 * @FilePath: /thesis/hardware/rtl/compute/post_process/scale.sv
 */

`timescale 1ns/1ps

module scale #(
    parameter int ACC_WIDTH = 32    ,
    parameter int INT_WIDTH = 8
)(
    input   logic signed [ACC_WIDTH-1:0]    data_i      ,
    input   logic                           has_scale_i ,
    input   logic [7:0]                     shift_num_i ,

    output  logic[INT_WIDTH-1:0]    quant_o
);

    logic signed [ACC_WIDTH-1:0]    shifted_val ;

    assign shifted_val = (has_scale_i) ? (data_i >>> shift_num_i) : data_i ;
    assign quant_o = saturate_cast(shifted_val) ;

    function automatic logic signed [INT_WIDTH-1 : 0] saturate_cast(
        input   logic signed [ACC_WIDTH-1 : 0]  val
    );
        if(val > 127)
            return 8'd127;
        else if(val < -128)
            return -8'd128;
        else
            return val[INT_WIDTH-1 : 0];
    endfunction

endmodule : scale
