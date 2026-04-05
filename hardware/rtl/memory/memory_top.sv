/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 11:12:46
 * @LastEditTime: 2026-04-05 16:41:06
 * @LastEditors: Qiao Zhang
 * @Description: Integrated Memory Subsystem Top-Level.
 *
 * - - -        ARCHITECTURAL HIERARCHY:        - - -
 * 1. L2 Layer (Centralized Storage): Large SRAM clusters (Ping-Pong) that interface
 *    with the System DMA. These act as the primary data staging area.
 * 2. L1 Layer (Array-Private Buffers): Specialized hardware-managed buffers
 *    (Skew Engines, FIFOs, and Shift Registers) that transform L2 vectors into
 *    the temporal-spatial wavefront required by the Systolic Array.
 *
 * - - -        DATAFLOW:                       - - -
 * DRAM -> System DMA -> L2 Buffers -> AGU -> L1 Buffers (Skew/Format) -> Systolic Array.
 * @FilePath: /thesis/hardware/rtl/memory/memory_top.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module memory_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. System DMA Interface (L2 Ingress Port)
    // -------------------------------------------------------------------------
    // L2 IFMap Load Port
    input  logic                                dma_ifmap_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_ifmap_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_ifmap_wdata_i [L2_IFMAP_BANK],

    // L2 Weight Load Port
    input  logic                                dma_wgt_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_wdata_i [L2_WEIGHT_BANK],

    // L2 Bias Load Port
    input  logic                                dma_bias_en_i,
    input  logic [L2_BIAS_BANK_AW-1:0]          dma_bias_bank_i,
    input  logic [L2_BIAS_AW-1:0]               dma_bias_addr_i,
    input  logic signed [WORD_W-1:0]            dma_bias_wdata_i,

    // -------------------------------------------------------------------------
    // 2. CSU Control Interface (Task Scheduling & Addressing)
    // -------------------------------------------------------------------------
    // IFMap Data-path Control
    input  logic                                csu_l2_ifmap_rd_en_i,
    input  logic [L2_IFMAP_AW-1:0]              csu_l2_ifmap_rd_addr_i,
    input  logic                                csu_ifmap_sel_i,
    input  logic [L2_IFMAP_BANK-1:0]            csu_ifmap_col_mask_i,
    input  logic                                csu_l1_ifmap_pop_i,
    input  logic                                csu_l1_ifmap_reload_i,
    input  logic                                csu_is_multi_ic_i,
    input  logic                                fc_mode_i,
    input  logic [KERNEL_WIDTH-1:0]             kernel_w_i,
    input  logic [KERNEL_WIDTH-1:0]             kernel_h_i,
    input  logic [HALFWORD_W-1:0]               csu_l1_ifmap_mask_i,

    // Weight Data-path Control
    input  logic                                csu_l2_wgt_rd_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             csu_l2_wgt_rd_addr_i,
    input  logic                                csu_wgt_sel_i,
    input  logic [L2_WEIGHT_BANK-1:0]           csu_wgt_row_mask_i,
    input  logic                                csu_l1_wgt_pop_i,
    input  logic                                csu_l1_wgt_reload_i,

    // Bias Data-path Control
    input  logic                                csu_l2_bias_rd_en_i,
    input  logic [L2_BIAS_AW-1:0]               csu_l2_bias_rd_addr_i,
    input  logic                                csu_bias_sel_i,
    input  logic [L2_BIAS_AW-1:0]               reg_bias_base_addr_i,
    input  logic                                csu_l1_bias_pop_i,

    // OFMap (Scratchpad) Data-path Control
    input  logic                                csu_ofmap_pp_sel_i,
    input  logic [BANK_NUM_W-1:0]               csu_wb_col_mask_i,
    input  logic                                csu_ofmap_wr_en_i,
    input  logic [3:0]                          csu_ofmap_wr_addr_i,
    input  logic signed [BYTE_W-1:0]            csu_ofmap_wr_data_i [BANK_NUM_W],
    input  logic                                csu_ofmap_rd_en_i,
    input  logic [3:0]                          csu_ofmap_rd_addr_i,

    // -------------------------------------------------------------------------
    // 3. Compute Engine Interface (To Systolic Array)
    // -------------------------------------------------------------------------
    output logic                                ifmap_valid_o  [BANK_NUM_W],
    output logic signed [BYTE_W-1:0]            ifmap_data_o   [BANK_NUM_W],
    output logic                                weight_valid_o [L1_WEIGHT_WIDTH],
    output logic signed [BYTE_W-1:0]            weight_data_o  [L1_WEIGHT_WIDTH],
    output logic signed [WORD_W-1:0]            bias_data_o    [L1_BIAS_WIDTH],

    // Normalized OFMap Read-back (For Pooling or External DMA)
    output logic signed [BYTE_W-1:0]            ofmap_rd_data_o [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 4. Backpressure & Handshake Status (To CSU FSM)
    // -------------------------------------------------------------------------
    output logic                                l1_ifmap_almost_full_o,
    output logic                                l1_ifmap_empty_o,
    output logic                                l1_weight_almost_full_o,
    output logic                                l1_weight_empty_o,
    output logic                                l1_bias_full_o,
    output logic                                l1_bias_empty_o,
    output logic                                conv_row_has_fed_o,
    output logic                                conv_win_has_fed_o
);

    // -------------------------------------------------------------------------
    // A. L2 Storage Layer Instantiation
    // -------------------------------------------------------------------------

    // A1. L2 IFMap Buffer (Centralized input cache)
    logic                     l2_ifmap_valid_w;
    logic [L2_IFMAP_BANK-1:0] l2_ifmap_we_w;
    logic signed [BYTE_W-1:0] l2_ifmap_data_w [L2_IFMAP_BANK];

    l2memory_ifmap_buffer u_l2_ifmap (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .ifmap_sel_i                (csu_ifmap_sel_i),
        .ifmap_col_mask_i           (csu_ifmap_col_mask_i),
        .agu_ifmap_rd_en_i          (csu_l2_ifmap_rd_en_i),
        .agu_ifmap_addr_i           (csu_l2_ifmap_rd_addr_i),
        .l2_ifmap_valid_o           (l2_ifmap_valid_w),
        .l2_ifmap_we_o              (l2_ifmap_we_w),
        .l2_ifmap_data_o            (l2_ifmap_data_w),
        .dma_en_i                   (dma_ifmap_en_i),
        .dma_addr_i                 (dma_ifmap_addr_i),
        .dma_wdata_i                (dma_ifmap_wdata_i)
    );

    // A2. L2 Weight Buffer (Centralized weight cache)
    logic                      l2_wgt_valid_w;
    logic [L2_WEIGHT_BANK-1:0] l2_wgt_we_w;
    logic signed [BYTE_W-1:0]  l2_wgt_data_w [L2_WEIGHT_BANK];

    l2memory_weight_buffer u_l2_weight (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .pingpong_sel_i             (csu_wgt_sel_i),
        .row_mask_i                 (csu_wgt_row_mask_i),
        .dma_wgt_valid_i            (dma_wgt_en_i),
        .dma_wgt_addr_i             (dma_wgt_addr_i),
        .dma_wgt_data_i             (dma_wgt_wdata_i),
        .agu_wgt_rd_en_i            (csu_l2_wgt_rd_en_i),
        .agu_wgt_addr_i             (csu_l2_wgt_rd_addr_i),
        .l2_weight_valid_o          (l2_wgt_valid_w),
        .l2_weight_we_o             (l2_wgt_we_w),
        .l2_weight_data_o           (l2_wgt_data_w)
    );

    // A3. L2 Bias Buffer (Centralized bias cache)
    logic signed [WORD_W-1:0] l2_bias_data_vec_w [L2_BIAS_BANK];

    l2memory_bias_buffer u_l2_bias (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .bias_bank_sel_i            (csu_bias_sel_i),
        .l2_bias_wr_en_i            (dma_bias_en_i),
        .l2_bias_wr_bank_i          (dma_bias_bank_i),
        .l2_bias_wr_addr_i          (dma_bias_addr_i),
        .l2_bias_wr_data_i          (dma_bias_wdata_i),
        .agu_bias_rd_en_i           (csu_l2_bias_rd_en_i),
        .agu_bias_rd_addr_i         (csu_l2_bias_rd_addr_i),
        .l2_bias_data_vec_o         (l2_bias_data_vec_w)
    );

    // A4. L2 OFMap Scratchpad (Output normalization and tiling)
    l2memory_ofmap_buffer u_l2_ofmap (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .ofmap_pp_sel_i             (csu_ofmap_pp_sel_i),
        .wb_col_mask_i              (csu_wb_col_mask_i),
        .agu_wb_wr_en_i             (csu_ofmap_wr_en_i),
        .agu_wb_addr_i              (csu_ofmap_wr_addr_i),
        .agu_wb_data_i              (csu_ofmap_wr_data_i),
        .pool_dma_rd_en_i           (csu_ofmap_rd_en_i),
        .pool_dma_rd_addr_i         (csu_ofmap_rd_addr_i),
        .pool_dma_rd_data_o         (ofmap_rd_data_o)
    );

    // -------------------------------------------------------------------------
    // B. L1 Storage Layer Instantiation
    // -------------------------------------------------------------------------

    // B1. L1 IFMap Buffer: Manages horizontal sliding windows and diagonal skewing
    l1memory_ifmap_buffer #(
        .SR_CHAIN_WIDTH     (BANK_NUM_W)
    ) u_l1_ifmap (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .fc_mode_i                  (fc_mode_i),
        .skew_en_i                  (1'b1), // Systolic wavefront enabled by default
        .kernel_w_i                 (kernel_w_i),
        .kernel_h_i                 (kernel_h_i),
        .l1_ifmap_mask_i            (csu_l1_ifmap_mask_i),
        .conv_row_has_fed_o         (conv_row_has_fed_o),
        .conv_win_has_fed_o         (conv_win_has_fed_o),
        .pop_i                      (csu_l1_ifmap_pop_i),
        .reload_i                   (csu_l1_ifmap_reload_i),
        .is_multi_input_channels_i  (csu_is_multi_ic_i),
        .l2_ifmap_valid_i           (l2_ifmap_valid_w),
        .l2_ifmap_we_i              (l2_ifmap_we_w),
        .l2_ifmap_data_i            (l2_ifmap_data_w),
        .l1_ifmap_almost_full_o     (l1_ifmap_almost_full_o),
        .l1_ifmap_empty_o           (l1_ifmap_empty_o),
        .ifmap_valid_o              (ifmap_valid_o),
        .ifmap_data_o               (ifmap_data_o)
    );

    // B2. L1 Weight Buffer: Manages vertical systolic skewing for weight-stationary PEs
    l1memory_weight_buffer u_l1_weight (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .fc_mode_i                  (fc_mode_i),
        .skew_en_i                  (1'b1),
        .reload_i                   (csu_l1_wgt_reload_i),
        .pop_i                      (csu_l1_wgt_pop_i),
        .l1_weight_mask_i           (csu_wgt_row_mask_i),
        .l2_weight_valid_i          (l2_wgt_valid_w),
        .l2_weight_we_i             (l2_wgt_we_w),
        .l2_weight_data_i           (l2_wgt_data_w),
        .l1_weight_almost_full_o    (l1_weight_almost_full_o),
        .l1_weight_empty_o          (l1_weight_empty_o),
        .weight_valid_o             (weight_valid_o),
        .weight_data_o              (weight_data_o)
    );

    // B3. L1 Bias Buffer: Vector FIFO for synchronous bias preloading
    l1memory_bias_buffer u_l1_bias (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .l2_bias_valid_i            (csu_l2_bias_rd_en_i),
        .l2_bias_we_i               (csu_wgt_row_mask_i),
        .l2_bias_data_i             (l2_bias_data_vec_w),
        .l1_bias_full_o             (l1_bias_full_o),
        .l1_bias_empty_o            (l1_bias_empty_o),
        .preload_pulse_i            (csu_l1_bias_pop_i),
        .preload_mask_i             (csu_wgt_row_mask_i),
        .l1_bias_data_o             (bias_data_o)
    );

endmodule : memory_top
