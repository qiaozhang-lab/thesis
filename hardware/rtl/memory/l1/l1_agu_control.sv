/**
 * Author: Qiao Zhang
 * Date: 2026-03-22
 * Description: L1 AGU Control.
 *              - Mathematically perfect Zero-Bubble FSM.
 *              - FC Mode TILE_FLUSH transitions immediately (1-cycle datapath match).
 *              - CONV Mode TILE_FLUSH waits exactly 15 cycles for wavefront tail.
 * @FilePath: /thesis/hardware/rtl/memory/l1/l1_agu_control.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1_agu_control #(
    parameter int L2_ADDR_W = 10,
    parameter int INT_W     = 8
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,
    input  logic                        fc_mode_i,
    input  logic [7:0]                  kernel_k_i,
    input  logic [15:0]                 c_in_i,
    input  logic [7:0]                  img_w_i,
    input  logic [7:0]                  out_dim_i,
    input  logic                        start_compute_pulse_i,
    output logic                        mac_done_pulse_o,
    output logic                        l2_ifmap_re_o,
    output logic [L2_ADDR_W-1:0]        l2_ifmap_addr_o,
    input  logic [BANK_NUM_W*INT_W-1:0] l2_ifmap_rdata_i,
    output logic                        l2_weight_re_o,
    output logic [L2_ADDR_W-1:0]        l2_weight_addr_o,
    output logic                        l2_bias_re_o,
    output logic[L2_ADDR_W-1:0]        l2_bias_addr_o,
    output logic                        l1_preload_pulse_o,
    output logic                        l1_drop_en_o,
    output logic                        l1_shift_left_en_o,
    output logic signed[INT_W-1:0]     l1_halo_pixel_o,
    output logic                        l1_skew_en_o,
    output logic                        l1_array_drain_en_o
);

    typedef enum logic [3:0] {
        IDLE            = 4'd0,
        BIAS_FETCH      = 4'd1,
        BIAS_WAIT       = 4'd2,
        TILE_LOAD_ROW   = 4'd3,
        TILE_SLIDE_ROW  = 4'd4,
        TILE_FLUSH      = 4'd8,
        TILE_DRAIN      = 4'd5,
        NEXT_TILE       = 4'd6,
        WAIT_DONE       = 4'd7
    } state_t;

    state_t state_q, state_d;

    logic [7:0]  tile_x_q, tile_x_d;
    logic [7:0]  tile_y_q, tile_y_d;
    logic [7:0]  cnt_kx_q, cnt_kx_d;
    logic [7:0]  cnt_ky_q, cnt_ky_d;
    logic[15:0] cnt_c_q,  cnt_c_d;
    logic[4:0]  cnt_wait_q, cnt_wait_d;

    logic[L2_ADDR_W-1:0] weight_addr_q, weight_addr_d;
    logic[L2_ADDR_W-1:0] ifmap_addr_linear_q, ifmap_addr_linear_d;
    logic [L2_ADDR_W-1:0] channel_offset_q, channel_offset_d;
    logic [L2_ADDR_W-1:0] img_area_q, img_area_d;

    assign l1_halo_pixel_o = l2_ifmap_rdata_i[(BANK_NUM_W-1)*INT_W +: INT_W];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q             <= IDLE;
            tile_x_q            <= '0;
            tile_y_q            <= '0;
            cnt_kx_q            <= '0;
            cnt_ky_q            <= '0;
            cnt_c_q             <= '0;
            cnt_wait_q          <= '0;
            weight_addr_q       <= '0;
            ifmap_addr_linear_q <= '0;
            channel_offset_q    <= '0;
            img_area_q          <= '0;
        end else begin
            state_q             <= state_d;
            tile_x_q            <= tile_x_d;
            tile_y_q            <= tile_y_d;
            cnt_kx_q            <= cnt_kx_d;
            cnt_ky_q            <= cnt_ky_d;
            cnt_c_q             <= cnt_c_d;
            cnt_wait_q          <= cnt_wait_d;
            weight_addr_q       <= weight_addr_d;
            ifmap_addr_linear_q <= ifmap_addr_linear_d;
            channel_offset_q    <= channel_offset_d;
            img_area_q          <= img_area_d;
        end
    end

    always_comb begin
        state_d             = state_q;
        tile_x_d            = tile_x_q;
        tile_y_d            = tile_y_q;
        cnt_kx_d            = cnt_kx_q;
        cnt_ky_d            = cnt_ky_q;
        cnt_c_d             = cnt_c_q;
        cnt_wait_d          = cnt_wait_q;
        weight_addr_d       = weight_addr_q;
        ifmap_addr_linear_d = ifmap_addr_linear_q;
        channel_offset_d    = channel_offset_q;
        img_area_d          = img_area_q;

        mac_done_pulse_o    = 1'b0;
        l2_ifmap_re_o       = 1'b0;
        l2_weight_re_o      = 1'b0;
        l2_bias_re_o        = 1'b0;
        l1_preload_pulse_o  = 1'b0;
        l1_drop_en_o        = 1'b0;
        l1_shift_left_en_o  = 1'b0;
        l1_skew_en_o        = 1'b1;
        l1_array_drain_en_o = 1'b0;
        l2_ifmap_addr_o     = '0;
        l2_weight_addr_o    = weight_addr_q;
        l2_bias_addr_o      = '0;

        case (state_q)
            IDLE: begin
                if (start_compute_pulse_i) begin
                    tile_x_d            = '0;
                    tile_y_d            = '0;
                    weight_addr_d       = '0;
                    ifmap_addr_linear_d = '0;
                    channel_offset_d    = '0;
                    img_area_d          = L2_ADDR_W'(img_w_i) * L2_ADDR_W'(img_w_i);
                    state_d             = BIAS_FETCH;
                end
            end

            BIAS_FETCH: begin
                l2_bias_re_o       = 1'b1;
                l1_preload_pulse_o = 1'b1;
                cnt_wait_d         = '0;
                state_d            = BIAS_WAIT;
            end

            BIAS_WAIT: begin
                if (cnt_wait_q == 5'd15) begin
                    cnt_kx_d = '0;
                    cnt_ky_d = '0;
                    cnt_c_d  = '0;
                    state_d  = TILE_LOAD_ROW;
                end else begin
                    cnt_wait_d = cnt_wait_q + 5'd1;
                end
            end

            TILE_LOAD_ROW: begin
                l1_drop_en_o   = 1'b1;
                l2_ifmap_re_o  = 1'b1;
                l2_weight_re_o = 1'b1;

                if (fc_mode_i == 1'b1 || kernel_k_i == 8'd1) begin
                    l2_ifmap_addr_o     = ifmap_addr_linear_q;
                    ifmap_addr_linear_d = ifmap_addr_linear_q + L2_ADDR_W'(1);
                    weight_addr_d       = weight_addr_q + L2_ADDR_W'(1);

                    if (cnt_c_q == c_in_i - 16'd1) begin
                        cnt_c_d    = '0;
                        cnt_wait_d = '0;
                        state_d    = TILE_FLUSH;
                    end else begin
                        cnt_c_d    = cnt_c_q + 16'd1;
                        state_d    = TILE_LOAD_ROW;
                    end
                end else begin
                    l2_ifmap_addr_o = channel_offset_q +
                                      (L2_ADDR_W'(tile_y_q) + L2_ADDR_W'(cnt_ky_q)) * L2_ADDR_W'(img_w_i) +
                                      (L2_ADDR_W'(tile_x_q));

                    weight_addr_d   = weight_addr_q + L2_ADDR_W'(1);
                    cnt_kx_d        = 8'd1;
                    state_d         = TILE_SLIDE_ROW;
                end
            end

            TILE_SLIDE_ROW: begin
                l1_shift_left_en_o = 1'b1;
                l2_ifmap_re_o      = 1'b1;
                l2_weight_re_o     = 1'b1;

                l2_ifmap_addr_o = channel_offset_q +
                                  (L2_ADDR_W'(tile_y_q) + L2_ADDR_W'(cnt_ky_q)) * L2_ADDR_W'(img_w_i) +
                                  (L2_ADDR_W'(tile_x_q) + L2_ADDR_W'(cnt_kx_q));

                weight_addr_d   = weight_addr_q + L2_ADDR_W'(1);

                if (cnt_kx_q == kernel_k_i - 8'd1) begin
                    cnt_kx_d = '0;
                    if (cnt_ky_q == kernel_k_i - 8'd1) begin
                        cnt_ky_d = '0;
                        if (cnt_c_q == c_in_i - 16'd1) begin
                            cnt_c_d    = '0;
                            cnt_wait_d = '0;
                            state_d    = TILE_FLUSH;
                        end else begin
                            cnt_c_d          = cnt_c_q + 16'd1;
                            channel_offset_d = channel_offset_q + img_area_q;
                            state_d          = TILE_LOAD_ROW;
                        end
                    end else begin
                        cnt_ky_d = cnt_ky_q + 8'd1;
                        state_d  = TILE_LOAD_ROW;
                    end
                end else begin
                    cnt_kx_d = cnt_kx_q + 8'd1;
                end
            end

            TILE_FLUSH: begin
                if (fc_mode_i) begin
                    // PERFECT ZERO BUBBLE ALIGNMENT FOR FC MODE:
                    // Spend exactly 1 cycle here to match the L1 _d1 datapath register.
                    // This aligns drain_en perfectly with the falling edge of valid!
                    state_d = TILE_DRAIN;
                end else begin
                    // PERFECT ZERO BUBBLE ALIGNMENT FOR CONV MODE:
                    // Data propagation to Col 15 takes exactly 15 cycles!
                    if (cnt_wait_q == 5'd15) begin
                        cnt_wait_d = '0;
                        state_d    = TILE_DRAIN;
                    end else begin
                        cnt_wait_d = cnt_wait_q + 5'd1;
                    end
                end
            end

            TILE_DRAIN: begin
                l1_array_drain_en_o = 1'b1;
                if (cnt_wait_q == 5'd15) begin
                    state_d = NEXT_TILE;
                end else begin
                    cnt_wait_d = cnt_wait_q + 5'd1;
                end
            end

            NEXT_TILE: begin
                if (tile_x_q + 8'd16 >= out_dim_i) begin
                    tile_x_d = '0;
                    if (fc_mode_i) begin
                        mac_done_pulse_o = 1'b1;
                        state_d          = WAIT_DONE;
                    end else begin
                        if (tile_y_q + 8'd1 >= out_dim_i) begin
                            mac_done_pulse_o = 1'b1;
                            state_d          = WAIT_DONE;
                        end else begin
                            tile_y_d            = tile_y_q + 8'd1;
                            weight_addr_d       = '0;
                            channel_offset_d    = '0;
                            state_d             = BIAS_FETCH;
                        end
                    end
                end else begin
                    tile_x_d = tile_x_q + 8'd16;
                    if (fc_mode_i) begin
                        ifmap_addr_linear_d = '0;
                        state_d             = BIAS_FETCH;
                    end else begin
                        weight_addr_d       = '0;
                        channel_offset_d    = '0;
                        state_d             = BIAS_FETCH;
                    end
                end
            end

            WAIT_DONE: begin
                if (!start_compute_pulse_i) begin
                    state_d = IDLE;
                end
            end

            default: state_d = IDLE;
        endcase
    end
endmodule : l1_agu_control
