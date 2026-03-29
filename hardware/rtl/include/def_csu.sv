/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:29:02
 * @LastEditTime: 2026-03-27 16:57:18
 * @LastEditors: Qiao Zhang
 * @Description: Control & Status Unit definitions(Data types, Constant, ...) in the csu project
 * @FilePath: /thesis/hardware/rtl/include/def_csu.sv
 */

`ifndef DEF_CSU
    `define DEF_CSU
    `include "def_basic.sv"
    package def_csu;


        parameter int WORD_W = 32;
        parameter int BYTE_W = 8;

    endpackage

    import def_csu::*;

`endif
