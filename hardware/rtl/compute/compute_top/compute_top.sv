/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: Top-level Compute Subsystem.
 *        Integrates the Heterogeneous Systolic Array, Post-Processing Units (PPU),
 *        and Deskew FIFOs. Handles serial bias preloading and result draining.
 * @FilePath: /thesis/hardware/rtl/compute/compute_top/compute_top.sv
 */

`timescale 1ns/1ps

module compute_top #(
    parameter int ARRAY_H = 16, // Array Height
    parameter int ARRAY_W = 16, // Array Width
    parameter int INT_W   = 8,  // Activation/Weight bit-width
    parameter int ACC_W   = 32  // Accumulator bit-width
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Control & Configuration
    input  logic                        fc_mode_i,           // 1: Fully-Connected, 0: Convolution
    input  logic signed [INT_W-1:0]     broadcast_feature_i, // Feature broadcast for FC mode
    input  logic                        has_relu_i,          // Enable ReLU activation
    input  logic                        has_scale_i,         // Enable scaling/quantization
    input  logic [INT_W-1:0]            shift_num_i,         // Right-shift amount for scaling
    input  logic                        drain_en_i,          // Master trigger for result draining
    input  logic                        preload_i,           // Trigger for serial bias preloading

    // Data Inputs (Boundaries)
    input  logic signed [ACC_W-1:0]     bias_i [ARRAY_H],    // Parallel bias vector to be serialized
    input  logic                        din_west_valid_i [ARRAY_H],
    input  logic signed [INT_W-1:0]     din_west_data_i  [ARRAY_H],
    output logic                        din_west_ready_o [ARRAY_H],

    input  logic                        din_north_valid_i [ARRAY_W],
    input  logic signed [INT_W-1:0]     din_north_data_i  [ARRAY_W],
    output logic                        din_north_ready_o [ARRAY_W],

    // Final Processed Outputs
    output logic                        final_valid_o,
    output logic signed [INT_W-1:0]     final_data_o [ARRAY_W]
);

    // Internal signals
    logic signed [ACC_W-1:0] array_drain_out [ARRAY_W];
    logic signed [INT_W-1:0] ppu_quant_out   [ARRAY_W];
    logic                    deskew_valid_in [ARRAY_W];
    logic                    dout_east_ready  [ARRAY_H];
    logic                    dout_south_ready [ARRAY_W];

    // -------------------------------------------------------------------------
    // Serial Bias Preloading FSM
    // -------------------------------------------------------------------------
    // To ensure bias[0] stays in the top-most PE (Row 0), we must inject
    // the vector in reverse order (bias[15] first).
    logic [4:0]              preload_idx;
    logic                    sys_preload_en;
    logic signed [ACC_W-1:0] bias_shift_reg [ARRAY_H];
    logic signed [ACC_W-1:0] bias_serial_in;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            preload_idx    <= '0;
            sys_preload_en <= 1'b0;
            for (int i = 0; i < ARRAY_H; i++) bias_shift_reg[i] <= '0;
        end else begin
            if (preload_i) begin
                sys_preload_en <= 1'b1;
                preload_idx    <= 5'd0;
                bias_shift_reg <= bias_i;
            end else if (sys_preload_en) begin
                if (preload_idx == 5'd15) begin
                    sys_preload_en <= 1'b0;
                end else begin
                    preload_idx <= preload_idx + 1'b1;
                end
            end
        end
    end

    // Reverse injection logic: Index 0 -> bias[15], Index 15 -> bias[0]
    assign bias_serial_in = sys_preload_en ? bias_shift_reg[15 - preload_idx] : '0;

    // -------------------------------------------------------------------------
    // Systolic Draining Engine (Control Skewing)
    // -------------------------------------------------------------------------
    // Staggers the drain enable signal across the array width to match
    // the pipeline delay of the systolic architecture.
    logic [ARRAY_W-1:0] drain_en_sys;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            drain_en_sys <= '0;
        end else begin
            drain_en_sys <= {drain_en_sys[ARRAY_W-2:0], drain_en_i};
        end
    end

    genvar c;
    generate
        for (c = 0; c < ARRAY_W; c++) begin : gen_deskew_signals
            assign deskew_valid_in[c] = drain_en_sys[c];
        end
    endgenerate

    // Assign 1 to the ready signals
    always_comb begin
        for (int i = 0; i < ARRAY_H; i++) dout_east_ready[i]  = 1'b1;
        for (int i = 0; i < ARRAY_W; i++) dout_south_ready[i] = 1'b1;
    end

    // -------------------------------------------------------------------------
    // Module 1: 16x16 Systolic Array Core
    // -------------------------------------------------------------------------
    systolic_top #(
        .ARRAY_H (ARRAY_H),
        .ARRAY_W (ARRAY_W),
        .INT_W   (INT_W),
        .ACC_W   (ACC_W)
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

        // Boundary outputs (East/South) are unused in this subsystem top
        .dout_east_valid_o   (),
        .dout_east_data_o    (),
        .dout_east_ready_i   (dout_east_ready),
        .dout_south_valid_o  (),
        .dout_south_data_o   (),
        .dout_south_ready_i  (dout_south_ready),

        .drain_out_o         (array_drain_out)
    );

    // -------------------------------------------------------------------------
    // Module 2: Post-Processing Unit (PPU) Array
    // -------------------------------------------------------------------------
    // Performs ReLU, scaling, and quantization on the 32-bit accumulated results.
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

    // -------------------------------------------------------------------------
    // Module 3: Deskew FIFO
    // -------------------------------------------------------------------------
    // Aligns the staggered outputs from different columns back into a
    // single synchronized vector.
    deskew_fifo #(
        .ARRAY_W (ARRAY_W),
        .DATA_W  (INT_W)
    ) u_deskew_fifo (
        .clk_i         (clk_i),
        .rst_async_n_i (rst_async_n_i),
        .din_valid_i   (deskew_valid_in),
        .din_data_i    (ppu_quant_out),
        .dout_valid_o  (final_valid_o),
        .dout_data_o   (final_data_o)
    );

endmodule : compute_top
