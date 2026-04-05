/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 14:46:40
 * @LastEditTime: 2026-04-05 18:23:09
 * @LastEditors: Qiao Zhang
 * @Description: Accelerator Core Top Integration.
 *        Orchestrates the CSU (Control), Memory (Storage), and Compute (Execution)
 *        subsystems. Provides clean interfaces for CPU configuration, L2 DMA
 *        filling, and L2 DMA write-back.
 * @FilePath: /thesis/hardware/rtl/core/core_top.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_compute.sv"

module core_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. CPU Configuration Bus (Register Interface)
    // -------------------------------------------------------------------------
    input  logic                                cpu_we_i,
    input  logic [6:0]                          cpu_addr_i,
    input  logic [WORD_W-1:0]                   cpu_wdata_i,
    output logic [WORD_W-1:0]                   cpu_rdata_o,

    // -------------------------------------------------------------------------
    // 2. External DMA Ingress Bus (Filling L2 SRAM)
    // -------------------------------------------------------------------------
    // IFMap Filling
    input  logic                                dma_ifmap_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_ifmap_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_ifmap_wdata_i [L2_IFMAP_BANK],

    // Weight Filling
    input  logic                                dma_wgt_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_wdata_i [L2_WEIGHT_BANK],

    // Bias Filling
    input  logic                                dma_bias_en_i,
    input  logic [L2_BIAS_BANK_AW-1:0]          dma_bias_bank_i,
    input  logic [L2_BIAS_AW-1:0]               dma_bias_addr_i,
    input  logic signed [WORD_W-1:0]            dma_bias_wdata_i,

    // -------------------------------------------------------------------------
    // 3. External DMA Egress Bus (OFMap Write-back to DRAM)
    // -------------------------------------------------------------------------
    input  logic                                dma_ext_ready_i,
    output logic                                dma_ext_valid_o,
    output logic [WORD_W-1:0]                   dma_ext_addr_o,
    output logic signed [BYTE_W-1:0]            dma_ext_wdata_o [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 4. Global Compute Configuration
    // -------------------------------------------------------------------------
    input  logic                                has_relu_i,  // Enable ReLU activation
    input  logic                                has_scale_i, // Enable scaling/quantization

    // -------------------------------------------------------------------------
    // 5. System Interrupt
    // -------------------------------------------------------------------------
    output logic                                irq_o        // Triggered on Task/Layer completion
);

    // -------------------------------------------------------------------------
    // Internal Wire Declarations
    // -------------------------------------------------------------------------

    // A. CSU <-> Compute (Control & Feedback)
    logic                       fc_mode_w;
    logic [BYTE_W-1:0]          shift_num_w;
    logic                       compute_preload_w;
    logic                       compute_drain_w;
    logic                       compute_final_valid_w;
    logic signed [BYTE_W-1:0]   compute_final_data_w [BANK_NUM_W];

    // B. CSU <-> Memory (Addressing & Bank Selection)
    logic                       csu_l2_ifmap_rd_en_w;
    logic [L2_IFMAP_AW-1:0]     csu_l2_ifmap_rd_addr_w;
    logic                       csu_ifmap_sel_w;
    logic [L2_IFMAP_BANK-1:0]   csu_ifmap_col_mask_w;

    logic                       csu_l2_wgt_rd_en_w;
    logic [L2_WEIGHT_AW-1:0]    csu_l2_wgt_rd_addr_w;
    logic                       csu_wgt_sel_w;
    logic [L2_WEIGHT_BANK-1:0]  csu_wgt_row_mask_w;

    logic                       csu_l2_bias_rd_en_w;
    logic [L2_BIAS_AW-1:0]      csu_l2_bias_rd_addr_w;
    logic                       csu_bias_sel_w;

    logic                       csu_ofmap_pp_sel_w;
    logic [BANK_NUM_W-1:0]      csu_wb_col_mask_w;
    logic                       csu_ofmap_wr_en_w;
    logic [3:0]                 csu_ofmap_wr_addr_w;
    logic signed [BYTE_W-1:0]   csu_ofmap_wr_data_w [BANK_NUM_W];
    logic                       csu_ofmap_rd_en_w;
    logic [3:0]                 csu_ofmap_rd_addr_w;
    logic signed [BYTE_W-1:0]   ofmap_rd_data_w [BANK_NUM_W];

    // C. CSU <-> Memory (L1 Status & Handshaking)
    logic                       l1_ifmap_pop_w;
    logic                       l1_ifmap_reload_w;
    logic                       l1_ifmap_empty_w;
    logic                       l1_ifmap_almost_full_w;
    logic                       conv_row_has_fed_w;
    logic                       conv_win_has_fed_w;

    logic                       l1_wgt_pop_w;
    logic                       l1_wgt_reload_w;
    logic                       l1_wgt_empty_w;
    logic                       l1_wgt_almost_full_w;

    logic                       l1_bias_pop_w;
    logic                       l1_bias_empty_w, l1_bias_full_w;
    logic [HALFWORD_W-1:0]      csu_l1_ifmap_mask_w;

    // Architectural parameters extracted from CSU registers
    logic [KERNEL_WIDTH-1:0]    kernel_w_w;
    logic [KERNEL_WIDTH-1:0]    kernel_h_w;
    logic                       is_multi_ic_w;

    // D. Memory <-> Compute (Data streaming)
    logic                       ifmap_valid_w  [BANK_NUM_W];
    logic signed [BYTE_W-1:0]   ifmap_data_w   [BANK_NUM_W];
    logic                       weight_valid_w [L1_WEIGHT_WIDTH];
    logic signed [BYTE_W-1:0]   weight_data_w  [L1_WEIGHT_WIDTH];
    logic signed [WORD_W-1:0]   bias_data_w    [L1_BIAS_WIDTH];

    // -------------------------------------------------------------------------
    // Subsystem 1: Control & Status Unit (CSU)
    // -------------------------------------------------------------------------
    csu_top u_csu (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .cpu_we_i                       (cpu_we_i),
        .cpu_addr_i                     (cpu_addr_i),
        .cpu_wdata_i                    (cpu_wdata_i),
        .cpu_rdata_o                    (cpu_rdata_o),

        // Compute Control
        .compute_preload_o              (compute_preload_w),
        .compute_drain_o                (compute_drain_w),
        .fc_mode_o                      (fc_mode_w),
        .shift_num_o                    (shift_num_w),
        .compute_win_done_i             (1'b0),                 // Internal FSM managed
        .compute_final_valid_i          (compute_final_valid_w),
        .compute_final_data_i           (compute_final_data_w),

        // Memory Addressing & Routing
        .csu_l2_ifmap_rd_en_o           (csu_l2_ifmap_rd_en_w),
        .csu_l2_ifmap_rd_addr_o         (csu_l2_ifmap_rd_addr_w),
        .l2_ifmap_data_i                ('{default: '0}),       // Data bypasses CSU
        .csu_ifmap_sel_o                (csu_ifmap_sel_w),
        .csu_ifmap_col_mask_o           (csu_ifmap_col_mask_w),

        .csu_l2_wgt_rd_en_o             (csu_l2_wgt_rd_en_w),
        .csu_l2_wgt_rd_addr_o           (csu_l2_wgt_rd_addr_w),
        .l2_wgt_data_i                  ('{default: '0}),
        .csu_wgt_sel_o                  (csu_wgt_sel_w),
        .csu_wgt_row_mask_o             (csu_wgt_row_mask_w),

        .csu_l2_bias_rd_en_o            (csu_l2_bias_rd_en_w),
        .csu_l2_bias_rd_addr_o          (csu_l2_bias_rd_addr_w),
        .csu_bias_sel_o                 (csu_bias_sel_w),
        .l2_bias_data_i                 ('{default: '0}),

        .csu_ofmap_pp_sel_o             (csu_ofmap_pp_sel_w),
        .csu_wb_col_mask_o              (csu_wb_col_mask_w),
        .csu_ofmap_wr_en_o              (csu_ofmap_wr_en_w),
        .csu_ofmap_wr_addr_o            (csu_ofmap_wr_addr_w),
        .csu_ofmap_wr_data_o            (csu_ofmap_wr_data_w),
        .csu_ofmap_rd_en_o              (csu_ofmap_rd_en_w),
        .csu_ofmap_rd_addr_o            (csu_ofmap_rd_addr_w),
        .ofmap_rd_data_i                (ofmap_rd_data_w),

        // Parameter Projection
        .kernel_w_o                     (kernel_w_w),
        .kernel_h_o                     (kernel_h_w),
        .is_multi_ic_o                  (is_multi_ic_w),

        // L1 Handshaking
        .l1_ifmap_pop_o                 (l1_ifmap_pop_w),
        .l1_ifmap_reload_o              (l1_ifmap_reload_w),
        .l1_ifmap_empty_i               (l1_ifmap_empty_w),
        .l1_ifmap_almost_full_i         (l1_ifmap_almost_full_w),
        .conv_row_has_fed_i             (conv_row_has_fed_w),
        .conv_win_has_fed_i             (conv_win_has_fed_w),
        .csu_l1_ifmap_mask_o            (csu_l1_ifmap_mask_w),

        .l1_wgt_pop_o                   (l1_wgt_pop_w),
        .l1_wgt_reload_o                (l1_wgt_reload_w),
        .l1_wgt_empty_i                 (l1_wgt_empty_w),
        .l1_wgt_almost_full_i           (l1_wgt_almost_full_w),

        .l1_bias_pop_o                  (l1_bias_pop_w),
        .l1_bias_empty_i                (l1_bias_empty_w),
        .l1_bias_full_i                 (l1_bias_full_w),

        // DMA Write-back Handshake
        .dma_ext_ready_i                (dma_ext_ready_i),
        .dma_ext_valid_o                (dma_ext_valid_o),
        .dma_ext_addr_o                 (dma_ext_addr_o),
        .dma_ext_wdata_o                (dma_ext_wdata_o),

        .irq_o                          (irq_o)
    );

    // -------------------------------------------------------------------------
    // Subsystem 2: Memory Hierarchy (L1/L2 Buffers)
    // -------------------------------------------------------------------------
    memory_top u_memory (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),

        // External Ingress (L2 Filling)
        .dma_ifmap_en_i                 (dma_ifmap_en_i),
        .dma_ifmap_addr_i               (dma_ifmap_addr_i),
        .dma_ifmap_wdata_i              (dma_ifmap_wdata_i),

        .dma_wgt_en_i                   (dma_wgt_en_i),
        .dma_wgt_addr_i                 (dma_wgt_addr_i),
        .dma_wgt_wdata_i                (dma_wgt_wdata_i),

        .dma_bias_en_i                  (dma_bias_en_i),
        .dma_bias_bank_i                (dma_bias_bank_i),
        .dma_bias_addr_i                (dma_bias_addr_i),
        .dma_bias_wdata_i               (dma_bias_wdata_i),

        // CSU Directed Addressing & Configuration
        .csu_l2_ifmap_rd_en_i           (csu_l2_ifmap_rd_en_w),
        .csu_l2_ifmap_rd_addr_i         (csu_l2_ifmap_rd_addr_w),
        .csu_ifmap_sel_i                (csu_ifmap_sel_w),
        .csu_ifmap_col_mask_i           (csu_ifmap_col_mask_w),
        .csu_l1_ifmap_pop_i             (l1_ifmap_pop_w),
        .csu_l1_ifmap_reload_i          (l1_ifmap_reload_w),
        .csu_is_multi_ic_i              (is_multi_ic_w),
        .fc_mode_i                      (fc_mode_w),
        .kernel_w_i                     (kernel_w_w),
        .kernel_h_i                     (kernel_h_w),
        .csu_l1_ifmap_mask_i            (csu_l1_ifmap_mask_w),

        .csu_l2_wgt_rd_en_i             (csu_l2_wgt_rd_en_w),
        .csu_l2_wgt_rd_addr_i           (csu_l2_wgt_rd_addr_w),
        .csu_wgt_sel_i                  (csu_wgt_sel_w),
        .csu_wgt_row_mask_i             (csu_wgt_row_mask_w),
        .csu_l1_wgt_pop_i               (l1_wgt_pop_w),
        .csu_l1_wgt_reload_i            (l1_wgt_reload_w),

        .csu_l2_bias_rd_en_i            (csu_l2_bias_rd_en_w),
        .csu_l2_bias_rd_addr_i          (csu_l2_bias_rd_addr_w),
        .csu_bias_sel_i                 (csu_bias_sel_w),
        .reg_bias_base_addr_i           ('0), // Legacy port, internal address used
        .csu_l1_bias_pop_i              (l1_bias_pop_w),

        .csu_ofmap_pp_sel_i             (csu_ofmap_pp_sel_w),
        .csu_wb_col_mask_i              (csu_wb_col_mask_w),
        .csu_ofmap_wr_en_i              (csu_ofmap_wr_en_w),
        .csu_ofmap_wr_addr_i            (csu_ofmap_wr_addr_w),
        .csu_ofmap_wr_data_i            (csu_ofmap_wr_data_w),
        .csu_ofmap_rd_en_i              (csu_ofmap_rd_en_w),
        .csu_ofmap_rd_addr_i            (csu_ofmap_rd_addr_w),

        // Data Egress to Compute / Feedback to CSU
        .ofmap_rd_data_o                (ofmap_rd_data_w),
        .ifmap_valid_o                  (ifmap_valid_w),
        .ifmap_data_o                   (ifmap_data_w),
        .weight_valid_o                 (weight_valid_w),
        .weight_data_o                  (weight_data_w),
        .bias_data_o                    (bias_data_w),

        .l1_ifmap_almost_full_o         (l1_ifmap_almost_full_w),
        .l1_ifmap_empty_o               (l1_ifmap_empty_w),
        .l1_weight_almost_full_o        (l1_wgt_almost_full_w),
        .l1_weight_empty_o              (l1_wgt_empty_w),
        .l1_bias_full_o                 (l1_bias_full_w),
        .l1_bias_empty_o                (l1_bias_empty_w),
        .conv_row_has_fed_o             (conv_row_has_fed_w),
        .conv_win_has_fed_o             (conv_win_has_fed_w)
    );

    // -------------------------------------------------------------------------
    // Subsystem 3: Compute Core (Systolic Array & PPU)
    // -------------------------------------------------------------------------
    compute_top #(
        .ARRAY_H (16),
        .ARRAY_W (16),
        .INT_W   (8),
        .ACC_W   (32)
    ) u_compute (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),

        .fc_mode_i                      (fc_mode_w),
        // In FC mode, Bank 0 data is broadcast across the array
        .broadcast_feature_i            (ifmap_data_w[0]),

        .has_relu_i                     (has_relu_i),
        .has_scale_i                    (has_scale_i),
        .shift_num_i                    (shift_num_w),

        .drain_en_i                     (compute_drain_w),
        .preload_i                      (compute_preload_w),

        // Array Data Ingestion (Staggered Wavefront)
        .bias_i                         (bias_data_w),
        .din_west_valid_i               (weight_valid_w),
        .din_west_data_i                (weight_data_w),
        .din_west_ready_o               (), // Zero-bubble ingestion (FWFT design)

        .din_north_valid_i              (ifmap_valid_w),
        .din_north_data_i               (ifmap_data_w),
        .din_north_ready_o              (),

        // Result Egress (Normalized via Write-back Pipeline)
        .final_valid_o                  (compute_final_valid_w),
        .final_data_o                   (compute_final_data_w)
    );

endmodule : core_top
