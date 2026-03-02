/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-02 23:01:50
 * @LastEditTime: 2026-03-02 23:17:09
 * @LastEditors: Qiao Zhang
 * @Description: Global definitions(Data types, Constant, ...) in the total project
 * @FilePath: /thesis/hardware/rtl/include/definitions.sv
 */

`ifndef DEFINITIONS
    `define DEFINITIONS
    `timescale 1ns/1ps

    package definitions;

        enum logic[2:0] {
            Times2,
            Times1,
            Times0,
            TimesNeg1,
            TimesNeg2
        } BoothCodeType;


    endpackage

    import definitions::*;
`endif
