/**
 * Author: Qiao Zhang
 * Date: 2026-03-22
 * Description: IO Feature AGU.
 *              - L2 SRAM synchronous read latency bug (added WAIT_L2_RD).
 *              - DRAM address step to AXI standard Byte-Addressing.
 * @FilePath: /thesis/hardware/rtl/memory/l2/l2_agu_io_feature.sv
 */

`timescale 1ns/1ps

module l2_agu_io_feature #(
    parameter int AXI_ADDR_W = 32,
    parameter int L2_ADDR_W  = 10,
    parameter int L2_DATA_W  = 128
)(
    input  logic                    clk_i,
    input  logic                    rst_async_n_i,

    input  logic                    start_i,
    output logic                    done_o,
    input  logic                    rw_mode_i,

    input  logic [15:0]             req_h_size_i,
    input  logic [15:0]             req_w_size_i,
    input  logic[15:0]             req_c_size_i,

    input  logic signed [15:0]      orig_h_start_i,
    input  logic signed [15:0]      orig_w_start_i,
    input  logic signed [15:0]      img_h_max_i,
    input  logic signed [15:0]      img_w_max_i,

    input  logic [AXI_ADDR_W-1:0]   dram_base_addr_i,
    input  logic [AXI_ADDR_W-1:0]   stride_w_i,
    input  logic [AXI_ADDR_W-1:0]   stride_h_i,

    output logic                    dram_req_valid_o,
    output logic                    dram_req_rw_o,
    output logic [AXI_ADDR_W-1:0]   dram_req_addr_o,
    output logic [L2_DATA_W-1:0]    dram_req_wdata_o,
    input  logic                    dram_req_ready_i,

    input  logic                    dram_resp_valid_i,
    input  logic[L2_DATA_W-1:0]    dram_resp_data_i,
    output logic                    dram_resp_ready_o,

    output logic                    l2_we_o,
    output logic                    l2_re_o,
    output logic[L2_ADDR_W-1:0]    l2_addr_o,
    output logic[L2_DATA_W-1:0]    l2_wdata_o,
    input  logic[L2_DATA_W-1:0]    l2_rdata_i
);

    localparam int BYTE_STEP = L2_DATA_W / 8;

    typedef enum logic [3:0] {
        IDLE,
        EVAL_BOUNDS,
        WRITE_PAD,
        REQ_DRAM_RD,
        WAIT_DRAM_RD,
        READ_L2,
        WAIT_L2_RD,
        REQ_DRAM_WR,
        UPDATE_CNTS
    } state_t;

    state_t state_q, state_d;

    logic[15:0]             cnt_h_q, cnt_h_d, cnt_w_q, cnt_w_d, cnt_c_q, cnt_c_d;
    logic signed [15:0]      cur_orig_h_q, cur_orig_h_d, cur_orig_w_q, cur_orig_w_d;
    logic [AXI_ADDR_W-1:0]   base_h_q, base_h_d, base_w_q, base_w_d;
    logic[AXI_ADDR_W-1:0]   cur_dram_addr_q, cur_dram_addr_d;
    logic [L2_ADDR_W-1:0]    l2_addr_q, l2_addr_d;
    logic [L2_DATA_W-1:0]    l2_rdata_buf_q, l2_rdata_buf_d;

    logic is_pad;
    assign is_pad = (cur_orig_h_q < 0) || (cur_orig_h_q >= img_h_max_i) ||
                    (cur_orig_w_q < 0) || (cur_orig_w_q >= img_w_max_i);

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q         <= IDLE;
            cnt_h_q         <= '0; cnt_w_q <= '0; cnt_c_q <= '0;
            cur_orig_h_q    <= '0; cur_orig_w_q <= '0;
            base_h_q        <= '0; base_w_q <= '0; cur_dram_addr_q <= '0;
            l2_addr_q       <= '0; l2_rdata_buf_q <= '0;
        end else begin
            state_q         <= state_d;
            cnt_h_q         <= cnt_h_d; cnt_w_q <= cnt_w_d; cnt_c_q <= cnt_c_d;
            cur_orig_h_q    <= cur_orig_h_d; cur_orig_w_q <= cur_orig_w_d;
            base_h_q        <= base_h_d; base_w_q <= base_w_d; cur_dram_addr_q <= cur_dram_addr_d;
            l2_addr_q       <= l2_addr_d; l2_rdata_buf_q <= l2_rdata_buf_d;
        end
    end

    always_comb begin
        state_d          = state_q;
        cnt_h_d          = cnt_h_q; cnt_w_d = cnt_w_q; cnt_c_d = cnt_c_q;
        cur_orig_h_d     = cur_orig_h_q; cur_orig_w_d = cur_orig_w_q;
        base_h_d         = base_h_q; base_w_d = base_w_q; cur_dram_addr_d = cur_dram_addr_q;
        l2_addr_d        = l2_addr_q; l2_rdata_buf_d = l2_rdata_buf_q;

        done_o           = 1'b0;
        dram_req_valid_o = 1'b0; dram_req_rw_o = 1'b0;
        dram_req_addr_o  = cur_dram_addr_q; dram_req_wdata_o = l2_rdata_buf_q;
        dram_resp_ready_o= 1'b0;
        l2_we_o          = 1'b0; l2_re_o = 1'b0;
        l2_addr_o        = l2_addr_q; l2_wdata_o = '0;

        case (state_q)
            IDLE: begin
                if (start_i) begin
                    cnt_h_d      = '0; cnt_w_d = '0; cnt_c_d = '0; l2_addr_d = '0;
                    cur_orig_h_d = orig_h_start_i; cur_orig_w_d = orig_w_start_i;
                    base_h_d     = dram_base_addr_i; base_w_d = dram_base_addr_i;
                    cur_dram_addr_d = dram_base_addr_i;
                    state_d      = EVAL_BOUNDS;
                end
            end

            EVAL_BOUNDS: begin
                if (is_pad) begin
                    if (rw_mode_i == 1'b0) state_d = WRITE_PAD;
                    else                   state_d = UPDATE_CNTS;
                end else begin
                    if (rw_mode_i == 1'b0) state_d = REQ_DRAM_RD;
                    else                   state_d = READ_L2;
                end
            end

            WRITE_PAD: begin
                l2_we_o    = 1'b1;
                l2_wdata_o = '0;
                state_d    = UPDATE_CNTS;
            end

            REQ_DRAM_RD: begin
                dram_req_valid_o = 1'b1; dram_req_rw_o = 1'b0;
                if (dram_req_ready_i) state_d = WAIT_DRAM_RD;
            end

            WAIT_DRAM_RD: begin
                dram_resp_ready_o = 1'b1;
                if (dram_resp_valid_i) begin
                    l2_we_o    = 1'b1;
                    l2_wdata_o = dram_resp_data_i;
                    state_d    = UPDATE_CNTS;
                end
            end

            READ_L2: begin
                l2_re_o = 1'b1; // Assert read enable
                state_d = WAIT_L2_RD; // Wait 1 cycle for SRAM data
            end

            WAIT_L2_RD: begin
                l2_rdata_buf_d = l2_rdata_i; // Safely latch the valid SRAM data
                state_d        = REQ_DRAM_WR;
            end

            REQ_DRAM_WR: begin
                dram_req_valid_o = 1'b1; dram_req_rw_o = 1'b1;
                if (dram_req_ready_i) state_d = UPDATE_CNTS;
            end

            UPDATE_CNTS: begin
                l2_addr_d = l2_addr_q + L2_ADDR_W'(1);

                if (cnt_c_q == req_c_size_i - 1) begin
                    cnt_c_d = '0;
                    if (cnt_w_q == req_w_size_i - 1) begin
                        cnt_w_d      = '0;
                        cur_orig_w_d = orig_w_start_i;
                        if (cnt_h_q == req_h_size_i - 1) begin
                            done_o  = 1'b1;
                            state_d = IDLE;
                        end else begin
                            cnt_h_d         = cnt_h_q + 16'd1;
                            cur_orig_h_d    = cur_orig_h_q + 16'd1;
                            base_h_d        = base_h_q + stride_h_i;
                            base_w_d        = base_h_q + stride_h_i;
                            cur_dram_addr_d = base_h_q + stride_h_i;
                            state_d         = EVAL_BOUNDS;
                        end
                    end else begin
                        cnt_w_d         = cnt_w_q + 16'd1;
                        cur_orig_w_d    = cur_orig_w_q + 16'd1;
                        base_w_d        = base_w_q + stride_w_i;
                        cur_dram_addr_d = base_w_q + stride_w_i;
                        state_d         = EVAL_BOUNDS;
                    end
                end else begin
                    cnt_c_d         = cnt_c_q + 16'd1;
                    // Byte-addressing step for channel depth dimension
                    cur_dram_addr_d = cur_dram_addr_q + AXI_ADDR_W'(BYTE_STEP);
                    state_d         = EVAL_BOUNDS;
                end
            end
            default: state_d = IDLE;
        endcase
    end
endmodule : l2_agu_io_feature
