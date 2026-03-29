/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-18 20:12:13
 * @LastEditTime: 2026-03-23 18:33:27
 * @LastEditors: Qiao Zhang
 * @Description: L1 Local Memory Subsystem Top.
 *               Integrates L1 AGU Control, Bias Buffer, Weight Skew,
 *               and IFMap Line Buffer + Skew Engine.
 *               Acts as the ultimate "Data Spout" for the 16x16 Systolic Array,
 *               translating flat L2 SRAM data into sliding windows & skewed wavefronts.
 * @FilePath: /thesis/hardware/rtl/memory/l1/l1_memory_top.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1_memory_top #(
    parameter int L2_ADDR_W = 10
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        fc_mode_i,
    input  logic signed[INT_W-1:0]     broadcast_feature_i,
    input  logic [7:0]                  kernel_k_i,
    input  logic [15:0]                 c_in_i,
    input  logic [7:0]                  img_w_i,
    input  logic[7:0]                  out_dim_i,
    input  logic                        start_compute_pulse_i,
    output logic                        mac_done_pulse_o,
    output logic                        l1_array_drain_en_o,

    output logic                        l2_ifmap_re_o,
    output logic [L2_ADDR_W-1:0]        l2_ifmap_addr_o,
    input  logic [BANK_NUM_W*INT_W-1:0] l2_ifmap_rdata_i,

    output logic                        l2_weight_re_o,
    output logic [L2_ADDR_W-1:0]        l2_weight_addr_o,
    input  logic [BANK_NUM_H*INT_W-1:0] l2_weight_rdata_i,

    output logic                        l2_bias_re_o,
    output logic[L2_ADDR_W-1:0]        l2_bias_addr_o,
    input  logic [BANK_NUM_H*ACC_W-1:0] l2_bias_rdata_i,

    output logic                        ifmap_valid_o[BANK_NUM_W-1:0],
    output logic signed [INT_W-1:0]     ifmap_data_o[BANK_NUM_W-1:0],
    output logic                        weight_valid_o[BANK_NUM_H-1:0],
    output logic signed [INT_W-1:0]     weight_data_o [BANK_NUM_H-1:0],
    output logic                        bias_valid_o,
    output logic signed [ACC_W-1:0]     bias_data_o[BANK_NUM_H-1:0]
);

    logic l1_preload_pulse, l1_drop_en, l1_shift_left_en, l1_skew_en;
    logic signed[INT_W-1:0] l1_halo_pixel;

    logic l2_ifmap_valid_d1, l2_weight_valid_d1, l2_bias_valid_d1;
    logic l1_drop_en_d1, l1_shift_left_en_d1, l1_skew_en_d1;
    logic l1_preload_pulse_d1;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            l2_ifmap_valid_d1    <= 1'b0;
            l2_weight_valid_d1   <= 1'b0;
            l2_bias_valid_d1     <= 1'b0;
            l1_drop_en_d1        <= 1'b0;
            l1_shift_left_en_d1  <= 1'b0;
            l1_skew_en_d1        <= 1'b0;
            l1_preload_pulse_d1  <= 1'b0;
        end else begin
            l2_ifmap_valid_d1    <= l2_ifmap_re_o;
            l2_weight_valid_d1   <= l2_weight_re_o;
            l2_bias_valid_d1     <= l2_bias_re_o;

            l1_drop_en_d1       <= l1_drop_en;
            l1_shift_left_en_d1 <= l1_shift_left_en;
            l1_skew_en_d1       <= l1_skew_en;
            l1_preload_pulse_d1  <= l1_preload_pulse;
        end
    end

    l1_agu_control #(
        .L2_ADDR_W(L2_ADDR_W),
        .INT_W    (INT_W)
    ) u_l1_agu_control (
        .clk_i                 (clk_i),
        .rst_async_n_i         (rst_async_n_i),
        .fc_mode_i             (fc_mode_i),
        .kernel_k_i            (kernel_k_i),
        .c_in_i                (c_in_i),
        .img_w_i               (img_w_i),
        .out_dim_i             (out_dim_i),
        .start_compute_pulse_i (start_compute_pulse_i),
        .mac_done_pulse_o      (mac_done_pulse_o),
        .l2_ifmap_re_o         (l2_ifmap_re_o),
        .l2_ifmap_addr_o       (l2_ifmap_addr_o),
        .l2_ifmap_rdata_i      (l2_ifmap_rdata_i),
        .l2_weight_re_o        (l2_weight_re_o),
        .l2_weight_addr_o      (l2_weight_addr_o),
        .l2_bias_re_o          (l2_bias_re_o),
        .l2_bias_addr_o        (l2_bias_addr_o),
        .l1_preload_pulse_o    (l1_preload_pulse),
        .l1_drop_en_o          (l1_drop_en),
        .l1_shift_left_en_o    (l1_shift_left_en),
        .l1_halo_pixel_o       (l1_halo_pixel),
        .l1_skew_en_o          (l1_skew_en),
        .l1_array_drain_en_o   (l1_array_drain_en_o)
    );

    l1_bias_buffer u_l1_bias_buffer (
        .clk_i           (clk_i),
        .rst_async_n_i   (rst_async_n_i),
        .l2_valid_i      (l2_bias_valid_d1),
        .l2_data_i       (l2_bias_rdata_i),
        .preload_pulse_i (l1_preload_pulse_d1),
        .bias_valid_o    (bias_valid_o),
        .bias_data_o     (bias_data_o)
    );

    l1_weight_skew u_l1_weight_skew (
        .clk_i           (clk_i),
        .rst_async_n_i   (rst_async_n_i),
        .fc_mode_i       (fc_mode_i),
        .skew_en_i       (l1_skew_en_d1),
        .l2_valid_i      (l2_weight_valid_d1),
        .l2_data_i       (l2_weight_rdata_i),
        .weight_valid_o  (weight_valid_o),
        .weight_data_o   (weight_data_o)
    );

    l1_ifmap_line_skew #(
        .FIFO_DEPTH(4)
    ) u_l1_ifmap_line_skew (
        .clk_i               (clk_i),
        .rst_async_n_i       (rst_async_n_i),
        .fc_mode_i           (fc_mode_i),
        .broadcast_feature_i (broadcast_feature_i),
        .l2_valid_i          (l2_ifmap_valid_d1),
        .l2_data_i           (l2_ifmap_rdata_i),
        .drop_en_i           (l1_drop_en_d1),
        .shift_left_en_i     (l1_shift_left_en_d1),
        .halo_pixel_i        (l1_halo_pixel),
        .skew_en_i           (l1_skew_en_d1),
        .ifmap_valid_o       (ifmap_valid_o),
        .ifmap_data_o        (ifmap_data_o)
    );

endmodule : l1_memory_top
