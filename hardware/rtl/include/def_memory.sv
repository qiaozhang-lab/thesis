/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-15 20:00:35
 * @LastEditTime: 2026-04-05 00:06:26
 * @LastEditors: Qiao Zhang
 * @Description: Memory hierarchy definitions for the Systolic Array accelerator.
 *        Contains parameters for L1/L2 SRAM banks, depths, and address widths.
 * @FilePath: /thesis/hardware/rtl/include/def_memory.sv
 */

`ifndef DEF_MEMORY
`define DEF_MEMORY

`timescale 1ns/1ps

package def_memory;

    import def_basic::*;

    // -------------------------------------------------------------------------
    // Global Bank Configurations
    // -------------------------------------------------------------------------
    // Bank counts derived from systolic array dimensions
    parameter int BANK_NUM_W      = SYSTOLIC_ARRAY_W;
    parameter int BANK_NUM_H      = SYSTOLIC_ARRAY_H;

    // Bit-width required to index the banks
    parameter int BANK_WIDTH_W    = $clog2(BANK_NUM_W);
    parameter int BANK_WIDTH_H    = $clog2(BANK_NUM_H);

    // -------------------------------------------------------------------------
    // L1 SRAM Parameters (Local Scratchpad)
    // -------------------------------------------------------------------------
    // IFMap L1: Depth sized for kernel height; width accounts for convolution overlap
    parameter int L1_IFMAP_DEPTH  = MAX_KERNEL_H;
    parameter int L1_IFMAP_WIDTH  = BANK_NUM_W + MAX_KERNEL_W - 1;
    parameter int L1_IFMAP_AW     = $clog2(L1_IFMAP_DEPTH);

    // Weight L1: Local storage for weight stationary patterns
    parameter int L1_WEIGHT_DEPTH = 64;
    parameter int L1_WEIGHT_WIDTH = BANK_NUM_H;
    parameter int L1_WEIGHT_AW    = $clog2(L1_WEIGHT_DEPTH);

    // Bias L1: Local bias buffering
    parameter int L1_BIAS_DEPTH   = BANK_NUM_H;
    parameter int L1_BIAS_WIDTH   = BANK_NUM_W;
    parameter int L1_BIAS_AW      = $clog2(L1_BIAS_DEPTH);

    // -------------------------------------------------------------------------
    // L2 SRAM Parameters (Global Buffer)
    // -------------------------------------------------------------------------
    // L2 Bank Counts: Number of independent memory banks in L2
    parameter int L2_IFMAP_BANK     = BANK_NUM_W + MAX_KERNEL_W - 1;
    parameter int L2_OFMAP_BANK     = SYSTOLIC_ARRAY_W;
    parameter int L2_WEIGHT_BANK    = SYSTOLIC_ARRAY_H;
    parameter int L2_BIAS_BANK      = SYSTOLIC_ARRAY_W;

    // L2 Bank Address Widths: Bits needed to select a bank
    parameter int L2_IFMAP_BANK_AW  = $clog2(L2_IFMAP_BANK);
    parameter int L2_OFMAP_BANK_AW  = $clog2(L2_OFMAP_BANK);
    parameter int L2_WEIGHT_BANK_AW = $clog2(L2_WEIGHT_BANK);
    parameter int L2_BIAS_BANK_AW   = $clog2(L2_BIAS_BANK);

    // L2 Memory Depth: Number of words per bank
    parameter int L2_IFMAP_DEPTH    = 1024;
    parameter int L2_OFMAP_DEPTH    = 16;
    parameter int L2_WEIGHT_DEPTH   = 1024;
    parameter int L2_BIAS_DEPTH     = 16;

    // L2 Internal Address Widths: Bits needed to index within a bank
    parameter int L2_IFMAP_AW       = $clog2(L2_IFMAP_DEPTH);
    parameter int L2_OFMAP_AW       = $clog2(L2_OFMAP_DEPTH);
    parameter int L2_WEIGHT_AW      = $clog2(L2_WEIGHT_DEPTH);
    parameter int L2_BIAS_AW        = $clog2(L2_BIAS_DEPTH);

endpackage

// Export package to the global scope
import def_memory::*;

`endif // DEF_MEMORY
