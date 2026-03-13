/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 15:07:54
 * @LastEditTime: 2026-03-08 18:29:36
 * @LastEditors: Qiao Zhang
 * @Description: Define some important definitions(Data types, Constant, ...) in the total project
 * @FilePath: /thesis/hardware/rtl/include/def.sv
 */

`ifndef DEF
    `define DEF
    `timescale 1ns/1ps

    package def;

        // parameters define
        parameter int INT_WIDTH = 8;
        parameter int ACC_WIDTH = 32;
    endpackage

    import def::*;
`endif
