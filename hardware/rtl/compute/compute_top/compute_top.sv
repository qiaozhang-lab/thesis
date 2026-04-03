/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: The Ultimate Compute Subsystem Top.
 *               - 修复了 SystemVerilog 非合并数组隐式倒置连接的 Bug (统一为 [ARRAY_H])。
 *               - 修正了 Serial Bias 的注入顺序，确保 bias[0] 最后注入并停留在 row[0]。
 * @FilePath: /thesis/hardware/rtl/compute/compute_top/compute_top.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module compute_top #(
    parameter int ARRAY_H = 16,
    parameter int ARRAY_W = 16,
    parameter int INT_W   = 8,
    parameter int ACC_W   = 32
)(
    input  logic                                clk_i                           ,
    input  logic                                rst_async_n_i                   ,

    input  logic                                fc_mode_i                       ,
    // used in fc mode, connects to l1_ifmap_data[0]
    input  logic signed [INT_W-1:0]             broadcast_feature_i             ,
    input  logic                                has_relu_i                      ,
    input  logic                                has_scale_i                     ,
    input  logic [INT_W-1:0]                    shift_num_i                     ,

    input  logic                                drain_en_i                      ,

    input  logic                                preload_i                       ,
    input  logic signed [ACC_W-1:0]             bias_i [ARRAY_H]                ,
    input  logic                                din_west_valid_i[ARRAY_H]       ,
    input  logic signed [INT_W-1:0]             din_west_data_i [ARRAY_H]       ,
    output logic                                din_west_ready_o [ARRAY_H]      ,

    input  logic                                din_north_valid_i [ARRAY_W]     ,
    input  logic signed [INT_W-1:0]             din_north_data_i [ARRAY_W]      ,
    output logic                                din_north_ready_o [ARRAY_W]     ,

    output logic                                final_valid_o                   ,
    output logic signed [INT_W-1:0]             final_data_o[ARRAY_W]
);

    logic signed [ACC_W-1:0] array_drain_out [ARRAY_W];
    logic signed [INT_W-1:0] ppu_quant_out [ARRAY_W];
    logic                    deskew_valid_in [ARRAY_W];

    // ====================================================================
    // Serial Bias Preloading FSM
    // ====================================================================
    logic [4:0]                 preload_idx; // 改为正向递增计数器
    logic                       sys_preload_en;
    logic signed[ACC_W-1:0]    bias_shift_reg[ARRAY_H];
    logic signed[ACC_W-1:0]    bias_serial_in;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            preload_idx    <= '0;
            sys_preload_en <= 1'b0;
            for(int i = 0; i < ARRAY_H; i++) bias_shift_reg[i] <= '0;
        end else begin
            if (preload_i) begin
                sys_preload_en <= 1'b1;
                preload_idx    <= 5'd0;    // [Bug Fix] 从 0 开始计数
                bias_shift_reg <= bias_i;  // Latch dense vector
            end else if (sys_preload_en) begin
                if (preload_idx == 5'd15) begin
                    sys_preload_en <= 1'b0;
                end else begin
                    preload_idx <= preload_idx + 1'b1;
                end
            end
        end
    end

    // [Bug Fix] 明确注入顺序：preload_idx为0时注入[15]到达底层，为15时注入[0]停在顶层
    assign bias_serial_in = sys_preload_en ? bias_shift_reg[15 - preload_idx] : '0;

    // ====================================================================
    // Systolic Draining Engine
    // ====================================================================
    logic drain_en_sys[ARRAY_W];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for(int i = 0; i < ARRAY_W; i++) drain_en_sys[i] <= 1'b0;
        end else begin
            drain_en_sys[0] <= drain_en_i;
            for(int i = 1; i < ARRAY_W; i++) drain_en_sys[i] <= drain_en_sys[i-1];
        end
    end

    genvar c;
    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_deskew_valid
            assign deskew_valid_in[c] = drain_en_sys[c];
        end
    endgenerate

    // Module 1: 16x16 Systolic Array
    systolic_top #(
        .ARRAY_H(ARRAY_H),
        .ARRAY_W(ARRAY_W),
        .INT_W  (INT_W),
        .ACC_W  (ACC_W)
    ) u_systolic_array (
        .clk_i               (clk_i),
        .rst_async_n_i       (rst_async_n_i),
        .fc_mode_i           (fc_mode_i),
        .broadcast_feature_i (broadcast_feature_i),

        .preload_global_i    (sys_preload_en),
        .bias_serial_i       (bias_serial_in),
        .drain_en_i          (drain_en_sys),

        .din_west_valid_i    (din_west_valid_i),
        .din_west_data_i     (din_west_data_i),
        .din_west_ready_o    (din_west_ready_o),
        .din_north_valid_i   (din_north_valid_i),
        .din_north_data_i    (din_north_data_i),
        .din_north_ready_o   (din_north_ready_o),

        .dout_east_valid_o   (),
        .dout_east_data_o    (),
        .dout_east_ready_i   ('{default: 1'b1}),
        .dout_south_valid_o  (),
        .dout_south_data_o   (),
        .dout_south_ready_i  ('{default: 1'b1}),

        .drain_out_o         (array_drain_out)
    );

    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_ppu_array
            post_process u_ppu (
                .acc_raw_i   (array_drain_out[c]),
                .has_relu_i  (has_relu_i),
                .has_scale_i (has_scale_i),
                .shift_num_i (shift_num_i),
                .quant_o     (ppu_quant_out[c])
            );
        end
    endgenerate

    deskew_fifo #(.ARRAY_W(ARRAY_W), .DATA_W(INT_W)) u_deskew_fifo (
        .clk_i         (clk_i),
        .rst_async_n_i (rst_async_n_i),
        .din_valid_i   (deskew_valid_in),
        .din_data_i    (ppu_quant_out),
        .dout_valid_o  (final_valid_o),
        .dout_data_o   (final_data_o)
    );

endmodule : compute_top
