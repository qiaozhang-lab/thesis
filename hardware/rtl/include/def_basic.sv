/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:49:24
 * @LastEditTime: 2026-03-31 16:30:17
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/include/def_basic.sv
 */

`ifndef DEF_BASIC
    `define DEF_BASIC

    package def_basic;
        // parameter int KERNEL_WIDTH = 3; // bits width of kernel, biggest is 3 bits
        // parameter int MAX_KERNEL_W = 2**KERNEL_WIDTH; // The biggest width of kernel
        // parameter int MAX_KERNEL_H = MAX_KERNEL_W;
        parameter int WORD_W            = 32;
        parameter int BYTE_W            = 8;
        parameter int HALFWORD_W        = 16;
    endpackage

    import def_basic::*;
`endif
