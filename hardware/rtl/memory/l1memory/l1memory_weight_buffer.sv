/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: L1 Weight Buffer & Skew Engine.
 *               -移除了 head_stage 延迟，实现基准 0-Cycle 延迟，完美对齐 IFMap Buffer！
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_weight_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1memory_weight_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        fc_mode_i,
    input  logic                        skew_en_i,
    input  logic                        reload_i,
    input  logic                        pop_i,

    input  logic[L1_WEIGHT_WIDTH-1:0]  l1_weight_mask_i,

    input  logic                        l2_weight_valid_i,
    input  logic [L1_WEIGHT_WIDTH-1:0]  l2_weight_we_i,
    input  logic signed [INT_W-1:0]     l2_weight_data_i[L1_WEIGHT_WIDTH],

    output logic                        l1_weight_almost_full_o,
    output logic                        l1_weight_empty_o,

    output logic                        weight_valid_o[L1_WEIGHT_WIDTH],
    output logic signed[INT_W-1:0]     weight_data_o[L1_WEIGHT_WIDTH]
);

    localparam logic[$clog2(L1_WEIGHT_DEPTH):0] FIFO_UPPER_LINE = ($clog2(L1_WEIGHT_DEPTH)+1)'(L1_WEIGHT_DEPTH - 2);

    logic signed [INT_W-1:0]            mems [L1_WEIGHT_DEPTH][L1_WEIGHT_WIDTH];
    logic[L1_WEIGHT_AW-1:0] wr_ptr;
    logic[L1_WEIGHT_AW-1:0] rd_ptr;
    logic[L1_WEIGHT_AW:0]   fifo_cnt;

    logic push;
    logic pop;

    assign push = l2_weight_valid_i && (fifo_cnt < L1_WEIGHT_DEPTH);
    assign pop  = pop_i && !l1_weight_empty_o;

    assign l1_weight_empty_o       = (fifo_cnt == 0);
    assign l1_weight_almost_full_o = (fifo_cnt >= FIFO_UPPER_LINE);

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fifo_logic
        if (!rst_async_n_i) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            fifo_cnt <= '0;
        end else begin
            if (reload_i) begin
                rd_ptr   <= '0;
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[0][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr   <= 1'b1;
                    fifo_cnt <= 1'b1;
                end else begin
                    wr_ptr   <= '0;
                    fifo_cnt <= '0;
                end
            end else begin
                // 原有正常读写及 fifo_cnt 更新逻辑保持不变
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[wr_ptr][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr <= (wr_ptr == (L1_WEIGHT_DEPTH - 1)) ? '0 : wr_ptr + 1'b1;
                end

                if (pop) begin
                    rd_ptr <= (rd_ptr == (L1_WEIGHT_DEPTH - 1)) ? '0 : rd_ptr + 1'b1;
                end

                if (push && !pop) fifo_cnt <= fifo_cnt + 1'b1;
                else if (!push && pop) fifo_cnt <= fifo_cnt - 1'b1;
            end
        end
    end : fifo_logic

    logic signed [INT_W-1:0] fwft_data[L1_WEIGHT_WIDTH];
    always_comb begin
        for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr][i];
        end
    end

    // ====================================================================
    // PART 2: Skew Engine (Wavefront Generator)
    // ====================================================================
    generate
        for (genvar i = 0; i < L1_WEIGHT_WIDTH; i++) begin : gen_weight_skew_lanes
            wire signed[INT_W-1:0] fc_slice = l1_weight_mask_i[i] ? fwft_data[i] : '0;
            //[Bug Fix] 基于 FWFT 的 0 拍组合逻辑 Valid
            wire pop_valid = pop && l1_weight_mask_i[i];

            if (i == 0) begin : gen_row_0
                // Row 0 没有任何打拍，纯组合输出，与 IFMap FSM 完美对齐
                assign weight_valid_o[0] = fc_mode_i ? pop : pop_valid;
                assign weight_data_o[0]  = fc_slice;
            end else begin : gen_row_delayed
                logic signed[INT_W-1:0] sr_data [i-1:0];
                logic                    sr_valid[i-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        // 第一个 stage 直接从 0 拍的组合逻辑抓取数据
                        sr_data[0]  <= fc_slice;
                        sr_valid[0] <= pop_valid;
                        for (int k = 1; k < i; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end
                end

                assign weight_valid_o[i] = fc_mode_i ? pop : sr_valid[i-1];
                assign weight_data_o[i]  = fc_mode_i ? fc_slice : sr_data[i-1];
            end
        end
    endgenerate

endmodule : l1memory_weight_buffer
