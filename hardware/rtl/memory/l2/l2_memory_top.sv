/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-22
 * @Description: L2 Memory Subsystem Top.
 *               - Integrates Dual-buffer IO Features (Ping-Pong + Layer Swapping).
 *               - Integrates Weight and Bias Ping-Pong buffers.
 *               - Instantiates Dedicated AGU engines for seamless AXI/DRAM transfers.
 *               - Addressed Verilator width warnings via explicit bit-truncation.
 * @FilePath: /thesis/hardware/rtl/memory/l2/l2_memory_top.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l2_memory_top #(
    parameter int AXI_ADDR_W = 32,
    parameter int L2_ADDR_W  = 10
)(
    input  logic                            clk_i,
    input  logic                            rst_async_n_i,

    // =========================================================================
    // 1. Global Control & CSR Settings (From CSU)
    // =========================================================================
    input  logic                            layer_swap_i,
    input  logic                            ifmap_ping_active_i,
    input  logic                            ofmap_ping_active_i,
    input  logic                            weight_ping_active_i,
    input  logic                            bias_ping_active_i,
    input  logic                            spill_en_i,

    // AGU IFMap Config
    input  logic                            ifmap_start_i,
    output logic                            ifmap_done_o,
    input  logic [15:0]                     ifmap_req_h_size_i,
    input  logic[15:0]                     ifmap_req_w_size_i,
    input  logic[15:0]                     ifmap_req_c_size_i,
    input  logic signed[15:0]              ifmap_orig_h_start_i,
    input  logic signed[15:0]              ifmap_orig_w_start_i,
    input  logic signed[15:0]              ifmap_img_h_max_i,
    input  logic signed[15:0]              ifmap_img_w_max_i,
    input  logic[AXI_ADDR_W-1:0]           ifmap_dram_base_addr_i,
    input  logic [AXI_ADDR_W-1:0]           ifmap_stride_w_i,
    input  logic [AXI_ADDR_W-1:0]           ifmap_stride_h_i,

    // AGU OFMap Config (Spilling)
    input  logic                            ofmap_start_i,
    output logic                            ofmap_done_o,
    input  logic[AXI_ADDR_W-1:0]           ofmap_dram_base_addr_i,
    input  logic [AXI_ADDR_W-1:0]           ofmap_stride_w_i,
    input  logic [AXI_ADDR_W-1:0]           ofmap_stride_h_i,

    // AGU Weight Config
    input  logic                            weight_start_i,
    output logic                            weight_done_o,
    input  logic[AXI_ADDR_W-1:0]           weight_dram_base_addr_i,
    input  logic[L2_ADDR_W-1:0]            weight_req_length_i,

    // AGU Bias Config
    input  logic                            bias_start_i,
    output logic                            bias_done_o,
    input  logic [AXI_ADDR_W-1:0]           bias_dram_base_addr_i,
    input  logic [L2_ADDR_W-1:0]            bias_req_length_i,

    // =========================================================================
    // 2. Master AXI / DRAM Interfaces
    // =========================================================================
    // IFMap Read
    output logic                            dram_ifmap_req_valid_o,
    output logic[AXI_ADDR_W-1:0]           dram_ifmap_req_addr_o,
    input  logic                            dram_ifmap_req_ready_i,
    input  logic                            dram_ifmap_resp_valid_i,
    input  logic [BANK_NUM_W*INT_W-1:0]     dram_ifmap_resp_data_i,
    output logic                            dram_ifmap_resp_ready_o,

    // OFMap Write
    output logic                            dram_ofmap_req_valid_o,
    output logic [AXI_ADDR_W-1:0]           dram_ofmap_req_addr_o,
    output logic[BANK_NUM_W*INT_W-1:0]     dram_ofmap_req_wdata_o,
    input  logic                            dram_ofmap_req_ready_i,

    // Weight Read
    output logic                            dram_weight_req_valid_o,
    output logic [AXI_ADDR_W-1:0]           dram_weight_req_addr_o,
    input  logic                            dram_weight_req_ready_i,
    input  logic                            dram_weight_resp_valid_i,
    input  logic [BANK_NUM_H*INT_W-1:0]     dram_weight_resp_data_i,
    output logic                            dram_weight_resp_ready_o,

    // Bias Read
    output logic                            dram_bias_req_valid_o,
    output logic[AXI_ADDR_W-1:0]           dram_bias_req_addr_o,
    input  logic                            dram_bias_req_ready_i,
    input  logic                            dram_bias_resp_valid_i,
    input  logic[BANK_NUM_H*ACC_W-1:0]     dram_bias_resp_data_i,
    output logic                            dram_bias_resp_ready_o,

    // =========================================================================
    // 3. Slave Interfaces (Connected to L1 Subsystem)
    // =========================================================================
    input  logic                            l1_ifmap_re_i,
    input  logic[L2_ADDR_W-1:0]            l1_ifmap_addr_i,
    output logic[BANK_NUM_W*INT_W-1:0]     l1_ifmap_rdata_o,

    input  logic                            l1_ofmap_we_i,
    input  logic[L2_ADDR_W-1:0]            l1_ofmap_addr_i,
    input  logic[BANK_NUM_W*INT_W-1:0]     l1_ofmap_wdata_i,

    input  logic                            l1_weight_re_i,
    input  logic[L2_ADDR_W-1:0]            l1_weight_addr_i,
    output logic [BANK_NUM_H*INT_W-1:0]     l1_weight_rdata_o,

    input  logic                            l1_bias_re_i,
    input  logic[L2_ADDR_W-1:0]            l1_bias_addr_i,
    output logic [BANK_NUM_H*ACC_W-1:0]     l1_bias_rdata_o
);

    // Internal AGU-to-Buffer Connections
    logic                               agu_ifmap_we;
    logic [L2_ADDR_W-1:0]               agu_ifmap_addr;
    logic [BANK_NUM_W*INT_W-1:0]        agu_ifmap_wdata;

    logic                               agu_ofmap_re;
    logic[L2_ADDR_W-1:0]               agu_ofmap_addr;
    logic[BANK_NUM_W*INT_W-1:0]        agu_ofmap_rdata;

    logic                               agu_weight_we;
    logic [L2_ADDR_W-1:0]               agu_weight_addr;
    logic [BANK_NUM_H*INT_W-1:0]        agu_weight_wdata;

    logic                               agu_bias_we;
    logic[L2_ADDR_W-1:0]               agu_bias_addr;
    logic[BANK_NUM_H*ACC_W-1:0]        agu_bias_wdata;

    // =========================================================================
    // IO Feature Subsystem (IFMap & OFMap with X/Y Swapping)
    // =========================================================================
    l2_agu_io_feature #(
        .AXI_ADDR_W (AXI_ADDR_W),
        .L2_ADDR_W  (L2_ADDR_W),
        .L2_DATA_W  (BANK_NUM_W*INT_W)
    ) u_l2_agu_ifmap (
        .clk_i             (clk_i),
        .rst_async_n_i     (rst_async_n_i),
        .start_i           (ifmap_start_i),
        .done_o            (ifmap_done_o),
        .rw_mode_i         (1'b0), // 0 for IFMap Fetch
        .req_h_size_i      (ifmap_req_h_size_i),
        .req_w_size_i      (ifmap_req_w_size_i),
        .req_c_size_i      (ifmap_req_c_size_i),
        .orig_h_start_i    (ifmap_orig_h_start_i),
        .orig_w_start_i    (ifmap_orig_w_start_i),
        .img_h_max_i       (ifmap_img_h_max_i),
        .img_w_max_i       (ifmap_img_w_max_i),
        .dram_base_addr_i  (ifmap_dram_base_addr_i),
        .stride_w_i        (ifmap_stride_w_i),
        .stride_h_i        (ifmap_stride_h_i),
        .dram_req_valid_o  (dram_ifmap_req_valid_o),
        .dram_req_rw_o     (),
        .dram_req_addr_o   (dram_ifmap_req_addr_o),
        .dram_req_wdata_o  (),
        .dram_req_ready_i  (dram_ifmap_req_ready_i),
        .dram_resp_valid_i (dram_ifmap_resp_valid_i),
        .dram_resp_data_i  (dram_ifmap_resp_data_i),
        .dram_resp_ready_o (dram_ifmap_resp_ready_o),
        .l2_we_o           (agu_ifmap_we),
        .l2_re_o           (),
        .l2_addr_o         (agu_ifmap_addr),
        .l2_wdata_o        (agu_ifmap_wdata),
        .l2_rdata_i        ('0)
    );

    l2_agu_io_feature #(
        .AXI_ADDR_W (AXI_ADDR_W),
        .L2_ADDR_W  (L2_ADDR_W),
        .L2_DATA_W  (BANK_NUM_W*INT_W)
    ) u_l2_agu_ofmap (
        .clk_i             (clk_i),
        .rst_async_n_i     (rst_async_n_i),
        .start_i           (ofmap_start_i),
        .done_o            (ofmap_done_o),
        .rw_mode_i         (1'b1), // 1 for OFMap Spill
        .req_h_size_i      (ifmap_req_h_size_i),
        .req_w_size_i      (ifmap_req_w_size_i),
        .req_c_size_i      (ifmap_req_c_size_i),
        .orig_h_start_i    (16'd0),
        .orig_w_start_i    (16'd0),
        .img_h_max_i       (16'd32767),
        .img_w_max_i       (16'd32767),
        .dram_base_addr_i  (ofmap_dram_base_addr_i),
        .stride_w_i        (ofmap_stride_w_i),
        .stride_h_i        (ofmap_stride_h_i),
        .dram_req_valid_o  (dram_ofmap_req_valid_o),
        .dram_req_rw_o     (),
        .dram_req_addr_o   (dram_ofmap_req_addr_o),
        .dram_req_wdata_o  (dram_ofmap_req_wdata_o),
        .dram_req_ready_i  (dram_ofmap_req_ready_i),
        .dram_resp_valid_i (1'b0),
        .dram_resp_data_i  ('0),
        .dram_resp_ready_o (),
        .l2_we_o           (),
        .l2_re_o           (agu_ofmap_re),
        .l2_addr_o         (agu_ofmap_addr),
        .l2_wdata_o        (),
        .l2_rdata_i        (agu_ofmap_rdata)
    );

    // Truncated 10-bit AGU addresses to specific internal buffer sizes
    l2_io_feature_buffer u_l2_io_feature_buffer (
        .clk_i               (clk_i),
        .layer_swap_i        (layer_swap_i),
        .ifmap_ping_active_i (ifmap_ping_active_i),
        .ofmap_ping_active_i (ofmap_ping_active_i),
        .spill_en_i          (spill_en_i),
        .dma_ifmap_we_i      (agu_ifmap_we),
        .dma_ifmap_addr_i    (agu_ifmap_addr[L2_IFMAP_AW-1:0]),
        .dma_ifmap_wdata_i   (agu_ifmap_wdata),
        .l1_ifmap_re_i       (l1_ifmap_re_i),
        .l1_ifmap_addr_i     (l1_ifmap_addr_i[L2_IFMAP_AW-1:0]),
        .l1_ifmap_rdata_o    (l1_ifmap_rdata_o),
        .l1_ofmap_we_i       (l1_ofmap_we_i),
        .l1_ofmap_addr_i     (l1_ofmap_addr_i[L2_OFMAP_AW-1:0]),
        .l1_ofmap_wdata_i    (l1_ofmap_wdata_i),
        .dma_ofmap_re_i      (agu_ofmap_re),
        .dma_ofmap_addr_i    (agu_ofmap_addr[L2_OFMAP_AW-1:0]),
        .dma_ofmap_rdata_o   (agu_ofmap_rdata)
    );

    // =========================================================================
    // Weight Subsystem
    // =========================================================================
    l2_agu_linear_1d #(
        .AXI_ADDR_W (AXI_ADDR_W),
        .L2_ADDR_W  (L2_ADDR_W),
        .L2_DATA_W  (BANK_NUM_H*INT_W)
    ) u_l2_agu_weight (
        .clk_i             (clk_i),
        .rst_async_n_i     (rst_async_n_i),
        .start_i           (weight_start_i),
        .done_o            (weight_done_o),
        .dram_base_addr_i  (weight_dram_base_addr_i),
        .req_length_i      (weight_req_length_i),
        .dram_req_valid_o  (dram_weight_req_valid_o),
        .dram_req_addr_o   (dram_weight_req_addr_o),
        .dram_req_ready_i  (dram_weight_req_ready_i),
        .dram_resp_valid_i (dram_weight_resp_valid_i),
        .dram_resp_data_i  (dram_weight_resp_data_i),
        .dram_resp_ready_o (dram_weight_resp_ready_o),
        .l2_we_o           (agu_weight_we),
        .l2_waddr_o        (agu_weight_addr),
        .l2_wdata_o        (agu_weight_wdata)
    );

    // Truncated 10-bit AGU addresses to specific internal buffer sizes
    l2_weight_buffer u_l2_weight_buffer (
        .clk_i         (clk_i),
        .ping_active_i (weight_ping_active_i),
        .dma_we_i      (agu_weight_we),
        .dma_addr_i    (agu_weight_addr[L2_WEIGHT_AW-1:0]),
        .dma_wdata_i   (agu_weight_wdata),
        .l1_re_i       (l1_weight_re_i),
        .l1_addr_i     (l1_weight_addr_i[L2_WEIGHT_AW-1:0]),
        .l1_rdata_o    (l1_weight_rdata_o)
    );

    // =========================================================================
    // Bias Subsystem
    // =========================================================================
    l2_agu_linear_1d #(
        .AXI_ADDR_W (AXI_ADDR_W),
        .L2_ADDR_W  (L2_ADDR_W),
        .L2_DATA_W  (BANK_NUM_H*ACC_W)
    ) u_l2_agu_bias (
        .clk_i             (clk_i),
        .rst_async_n_i     (rst_async_n_i),
        .start_i           (bias_start_i),
        .done_o            (bias_done_o),
        .dram_base_addr_i  (bias_dram_base_addr_i),
        .req_length_i      (bias_req_length_i),
        .dram_req_valid_o  (dram_bias_req_valid_o),
        .dram_req_addr_o   (dram_bias_req_addr_o),
        .dram_req_ready_i  (dram_bias_req_ready_i),
        .dram_resp_valid_i (dram_bias_resp_valid_i),
        .dram_resp_data_i  (dram_bias_resp_data_i),
        .dram_resp_ready_o (dram_bias_resp_ready_o),
        .l2_we_o           (agu_bias_we),
        .l2_waddr_o        (agu_bias_addr),
        .l2_wdata_o        (agu_bias_wdata)
    );

    // Truncated 10-bit AGU addresses to specific internal buffer sizes
    l2_bias_buffer u_l2_bias_buffer (
        .clk_i         (clk_i),
        .ping_active_i (bias_ping_active_i),
        .dma_we_i      (agu_bias_we),
        .dma_addr_i    (agu_bias_addr[L2_BIAS_AW-1:0]),
        .dma_wdata_i   (agu_bias_wdata),
        .l1_re_i       (l1_bias_re_i),
        .l1_addr_i     (l1_bias_addr_i[L2_BIAS_AW-1:0]),
        .l1_rdata_o    (l1_bias_rdata_o)
    );

endmodule : l2_memory_top
