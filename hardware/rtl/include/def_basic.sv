/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:49:24
 * @LastEditTime: 2026-04-05 00:32:19
 * @LastEditors: Qiao Zhang
 * @Description: Basic architectural constants and global hardware parameters.
 *        Defines fundamental data widths and accelerator dimensions.
 * @FilePath: /thesis/hardware/rtl/include/def_basic.sv
 */

`ifndef DEF_BASIC
`define DEF_BASIC

`timescale 1ns/1ps

package def_basic;

    // -------------------------------------------------------------------------
    // Data Bit-Width Definitions
    // -------------------------------------------------------------------------
    parameter int WORD_W      = 32;    // Standard word width (32-bit)
    parameter int HALFWORD_W  = 16;    // Half-word width (16-bit)
    parameter int BYTE_W      = 8;     // Byte width (8-bit)

    // -------------------------------------------------------------------------
    // Convolution Kernel Constraints
    // -------------------------------------------------------------------------
    // Bit-width used to represent kernel sizes in control registers
    parameter int KERNEL_WIDTH = 3;

    // Maximum allowable dimensions for convolution kernels (e.g., 2^3 = 8)
    parameter int MAX_KERNEL_W = 1 << KERNEL_WIDTH;
    parameter int MAX_KERNEL_H = MAX_KERNEL_W;

    // -------------------------------------------------------------------------
    // Systolic Array Dimensions
    // -------------------------------------------------------------------------
    // The physical size of the Processing Element (PE) array
    // Currently configured as 16x16 based on HALFWORD_W
    parameter int SYSTOLIC_ARRAY_W = HALFWORD_W;
    parameter int SYSTOLIC_ARRAY_H = HALFWORD_W;

endpackage

// Export package to global scope for use in RTL modules
import def_basic::*;

`endif // DEF_BASIC
