/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-27 16:29:02
 * @LastEditTime: 2026-04-02 17:18:54
 * @LastEditors: Qiao Zhang
 * @Description: Control & Status Unit definitions(Data types, Constant, ...) in the csu project
 * @FilePath: /thesis/hardware/rtl/include/def_csu.sv
 */

`ifndef DEF_CSU
    `define DEF_CSU
    package def_csu;
        typedef struct packed {
            // [0x00] Global Control
            logic [7:0]  gctrl;         // [0]:START, [1]:MODE, [2]:SKEW, [3]:IC_LOOP,
                                        // [4]:POOL_EN, [6:5]:POOL_TYPE, [7]:WB_EXT_EN

            // [0x08, 0x0C] Task Limits
            logic[15:0] compute_num;    // Total compute times which is needed of this tile
            logic [15:0] tile_num;      // Total number of tiles
            logic [15:0] ic_num;        // Total number of input channels (IC)

            // [0x10, 0x14] Masks & Banks
            logic [15:0] row_mask;      // 16-bit weight row mask
            logic [22:0] col_mask;      // 23-bit IFMap/bias column mask (16+7)
            logic [1:0]  ifmap_sel;     // IFMap cluster select (A/B)
            logic [1:0]  ofmap_sel;     // OFMap cluster select (A/B - ping-pong)
            logic [1:0]  dma_sel;       // IFMap DMA load select
            logic        bias_sel;
            // [0x20 - 0x28] L2 Base Addresses
            logic [31:0] ifmap_base;    // Input feature map base address
            logic [31:0] wgt_base;      // Weight base address
            logic [31:0] bias_base;     // Bias base address

            // [0x30 - 0x3C] Geometry & Fetch
            logic [7:0]  k_w, k_h;      // Kernel width and height
            logic [7:0]  tile_w, tile_h;// Tile width and height
            logic [31:0] fc_len;        // Fully-connected layer cycle count
            logic [31:0] win_fetch_len; // Single-channel weight fetch length

            // [0x48 - 0x54] WB-EXT 4-Parameters (DRAM Write-back)
            logic [31:0] wb_ext_saddr;   // External start base address
            logic [31:0] wb_ext_istride; // Inter-image stride
            logic [31:0] wb_ext_lstride; // Line stride
            logic [15:0] activate_row;   // Effective write-back row count
            logic [15:0] activate_col;   // Effective write-back column count
        } csu_cfg_t;

    endpackage

    import def_csu::*;

`endif
