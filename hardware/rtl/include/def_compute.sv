/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 15:34:31
 * @LastEditTime: 2026-03-11 22:08:48
 * @LastEditors: Qiao Zhang
 * @Description: Post process definitions(Data types, Constant, ...) in the post_process project
 * @FilePath: /thesis/hardware/rtl/include/def_compute.sv
 */


 `ifndef DEF_COMPUTE
    `define DEF_COMPUTE
    `timescale 1ns/1ps

    package def_compute;
        parameter int DATA_W = 8  ;

        parameter int MATRIX_H = 16;
        parameter int MATRIX_W = 16;

        typedef enum logic[2:0] {
            Times2,
            Times1,
            Times0,
            TimesNeg1,
            TimesNeg2
        } BoothCodeType_t;
    endpackage

    import def_compute::*;
`endif
