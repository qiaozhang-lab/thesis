/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 18:22:01
 * @LastEditTime: 2026-03-08 22:44:49
 * @LastEditors: Qiao Zhang
 * @Description: A stream interface protocol(valid/ready) between data source/pe and pe/result output.
 * @FilePath: /thesis/hardware/rtl/compute/protocol/stream_if.sv
 */

 `ifndef STREAM_IF
    `define STREAM_IF

    `timescale 1ns/1ps
    `include "def_compute.sv"

    interface stream_if();

        logic                               valid   ;
        logic                               ready   ;
        logic signed [DATA_W-1 : 0]         data    ;

        // send valid and data signals to slave, receive ready signal from slave
        modport master (
            input      ready,
            output     valid,
            output     data
        );

        // receive valid signal from master, send data and ready signal to master
        modport slave (
            input      valid,
            input      data ,
            output     ready
        );

    endinterface : stream_if
`endif
