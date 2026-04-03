/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-15 20:00:35
 * @LastEditTime: 2026-04-02 18:52:18
 * @LastEditors: Qiao Zhang
 * @Description: Memory Unit definitions(Data types, Constant, ...) in the memory project
 * @FilePath: /thesis/hardware/rtl/include/def_memory.sv
 */

`ifndef     DEF_MEMORY
    `define     DEF_MEMORY

    package def_memory;

        parameter int KERNEL_WIDTH = 3; // bits width of kernel, biggest is 3 bits
        parameter int MAX_KERNEL_W = 2**KERNEL_WIDTH; // The biggest width of kernel
        parameter int MAX_KERNEL_H = MAX_KERNEL_W;

        // ==========================================
        // 1. Data Width Definitions
        // ==========================================
        parameter int INT_W = 8;
        parameter int ACC_W = 32;

        // ==========================================
        // 2. Physical Dimensions (Banks)
        // ==========================================
        // Must match the MAC array size (16x16)
        parameter int BANK_NUM_W   = 16; // 16 Banks for Width/IFMap/OFMap
        parameter int BANK_NUM_H   = 16; // 16 Banks for Height/Weight/Bias
        parameter int BANK_WIDTH_W = $clog2(BANK_NUM_W); // 4 bits
        parameter int BANK_WIDTH_H = $clog2(BANK_NUM_H); // 4 bits

        // ==========================================
        // 3. L2 SRAM BANK
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L2_IFMAP_BANK     = BANK_NUM_W + MAX_KERNEL_W -1; // 23 banks for width of l1 ifmap buffer
        parameter int L2_OFMAP_BANK     = 16;
        parameter int L2_WEIGHT_BANK    = 16;
        parameter int L2_BIAS_BANK      = 16;
        parameter int L2_IFMAP_BANK_AW  = $clog2(L2_IFMAP_BANK);
        parameter int L2_OFMAP_BANK_AW  = $clog2(L2_OFMAP_BANK);
        parameter int L2_WEIGHT_BANK_AW = $clog2(L2_WEIGHT_BANK);
        parameter int L2_BIAS_BANK_AW   = $clog2(L2_BIAS_BANK);

        // ==========================================
        // 4. L2 SRAM Depths (Per Bank)
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L2_IFMAP_DEPTH  = 1024;
        parameter int L2_OFMAP_DEPTH  = 16;
        parameter int L2_WEIGHT_DEPTH = 1024;
        parameter int L2_BIAS_DEPTH   = 16;

        // ==========================================
        // 5. L2 SRAM Address Widths
        // ==========================================
        parameter int L2_IFMAP_AW  = $clog2(L2_IFMAP_DEPTH);
        parameter int L2_OFMAP_AW  = $clog2(L2_OFMAP_DEPTH);
        parameter int L2_WEIGHT_AW = $clog2(L2_WEIGHT_DEPTH);
        parameter int L2_BIAS_AW   = $clog2(L2_BIAS_DEPTH);

        // ==========================================
        // 6. L1 SRAM Depths
        // ==========================================
        // Example Depths for Edge AI (Customizable)
        parameter int L1_IFMAP_DEPTH  = MAX_KERNEL_H; // 8
        parameter int L1_IFMAP_WIDTH  = BANK_NUM_W + MAX_KERNEL_W -1; // 23 banks for width of l1 ifmap buffer
        parameter int L1_BIAS_DEPTH   = BANK_NUM_H; // 16
        parameter int L1_BIAS_WIDTH   = BANK_NUM_W; // 16
        parameter int L1_WEIGHT_WIDTH = BANK_NUM_H;
        parameter int L1_WEIGHT_DEPTH = 64;

        // ==========================================
        // 7. L1 SRAM Address Widths
        // ==========================================
        parameter int L1_IFMAP_AW  = $clog2(L1_IFMAP_DEPTH);
        parameter int L1_WEIGHT_AW = $clog2(L1_WEIGHT_DEPTH);
        parameter int L1_BIAS_AW   = $clog2(L1_BIAS_DEPTH);
        // parameter int L1_OFMAP_AW  = $clog2(L2_OFMAP_DEPTH);
    endpackage

    import def_memory::*;
`endif
