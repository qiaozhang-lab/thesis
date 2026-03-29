/**
 * Author: Qiao Zhang
 * Date: 2026-03-22
 * Description: 1D Linear AGU for Weight and Bias Buffers.
 *              - Fixed DRAM address step to AXI standard Byte-Addressing.
 *              - Zero multiplication, ultra-low area overhead.
 * @FilePath: /thesis/hardware/rtl/memory/l2/l2_agu_linear_1d.sv
 */

`timescale 1ns/1ps

module l2_agu_linear_1d #(
    parameter int AXI_ADDR_W = 32,
    parameter int L2_ADDR_W  = 10,
    parameter int L2_DATA_W  = 128 // 128b for Weight, 512b for Bias
)(
    input  logic                    clk_i,
    input  logic                    rst_async_n_i,

    input  logic                    start_i,
    output logic                    done_o,
    input  logic [AXI_ADDR_W-1:0]   dram_base_addr_i,
    input  logic [L2_ADDR_W-1:0]    req_length_i,

    output logic                    dram_req_valid_o,
    output logic[AXI_ADDR_W-1:0]   dram_req_addr_o,
    input  logic                    dram_req_ready_i,

    input  logic                    dram_resp_valid_i,
    input  logic [L2_DATA_W-1:0]    dram_resp_data_i,
    output logic                    dram_resp_ready_o,

    output logic                    l2_we_o,
    output logic [L2_ADDR_W-1:0]    l2_waddr_o,
    output logic[L2_DATA_W-1:0]    l2_wdata_o
);

    localparam int BYTE_STEP = L2_DATA_W / 8;

    typedef enum logic [1:0] {
        IDLE,
        REQ_DRAM,
        WAIT_DRAM
    } state_t;

    state_t state_q, state_d;

    logic [L2_ADDR_W-1:0]  cnt_q, cnt_d;
    logic [AXI_ADDR_W-1:0] dram_addr_q, dram_addr_d;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q     <= IDLE;
            cnt_q       <= '0;
            dram_addr_q <= '0;
        end else begin
            state_q     <= state_d;
            cnt_q       <= cnt_d;
            dram_addr_q <= dram_addr_d;
        end
    end

    always_comb begin
        state_d     = state_q;
        cnt_d       = cnt_q;
        dram_addr_d = dram_addr_q;

        done_o            = 1'b0;
        dram_req_valid_o  = 1'b0;
        dram_req_addr_o   = dram_addr_q;
        dram_resp_ready_o = 1'b0;
        l2_we_o           = 1'b0;
        l2_waddr_o        = cnt_q;
        l2_wdata_o        = dram_resp_data_i;

        case (state_q)
            IDLE: begin
                if (start_i) begin
                    cnt_d       = '0;
                    dram_addr_d = dram_base_addr_i;
                    if (req_length_i > 0) state_d = REQ_DRAM;
                    else                  done_o  = 1'b1;
                end
            end
            REQ_DRAM: begin
                dram_req_valid_o = 1'b1;
                if (dram_req_ready_i) state_d = WAIT_DRAM;
            end
            WAIT_DRAM: begin
                dram_resp_ready_o = 1'b1;
                if (dram_resp_valid_i) begin
                    l2_we_o = 1'b1;
                    if (cnt_q == req_length_i - 1) begin
                        done_o  = 1'b1;
                        state_d = IDLE;
                    end else begin
                        cnt_d       = cnt_q + 1;
                        // BUG FIX: Step by byte size for standard AXI
                        dram_addr_d = dram_addr_q + AXI_ADDR_W'(BYTE_STEP);
                        state_d     = REQ_DRAM;
                    end
                end
            end
            default: state_d = IDLE;
        endcase
    end
endmodule : l2_agu_linear_1d
