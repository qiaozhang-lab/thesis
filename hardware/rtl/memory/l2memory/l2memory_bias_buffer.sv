/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-03 09:06:34
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_bias_buffer.sv
 */
`timescale 1ns/1ps
`include "def_memory.sv"
`include "def_basic.sv"

module l2memory_bias_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    input  logic                        bias_bank_sel_i, // 0: AGU->Ping, DMA->Pong

    // DMA 写入端：独立端口，与计算端掩码无关
    input  logic                        l2_bias_wr_en_i,
    input  logic [L2_BIAS_BANK_AW-1:0]  l2_bias_wr_bank_i,
    input  logic[L2_BIAS_AW-1:0]        l2_bias_wr_addr_i,
    input  logic signed[WORD_W-1:0]     l2_bias_wr_data_i,

    // AGU 读取端
    input  logic                        agu_bias_rd_en_i,
    input  logic[L2_BIAS_AW-1:0]        agu_bias_rd_addr_i,
    output logic signed [WORD_W-1:0]    l2_bias_data_vec_o[L2_BIAS_BANK]
);

    logic signed [WORD_W-1:0] ping_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];
    logic signed[WORD_W-1:0] pong_ram [L2_BIAS_BANK][L2_BIAS_DEPTH];

    genvar b;
    generate
        for (b = 0; b < L2_BIAS_BANK; b++) begin : gen_bias_write
            always_ff @(posedge clk_i) begin
                if (l2_bias_wr_en_i && (l2_bias_wr_bank_i == (L2_BIAS_BANK_AW)'(b))) begin
                    if (bias_bank_sel_i == 1'b0) begin
                        pong_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end else begin
                        ping_ram[b][l2_bias_wr_addr_i] <= l2_bias_wr_data_i;
                    end
                end
            end
        end
    endgenerate

    always_comb begin
        for (int j = 0; j < L2_BIAS_BANK; j++) begin
            if (bias_bank_sel_i == 1'b0)
                l2_bias_data_vec_o[j] = ping_ram[j][agu_bias_rd_addr_i];
            else
                l2_bias_data_vec_o[j] = pong_ram[j][agu_bias_rd_addr_i];
        end
    end

endmodule : l2memory_bias_buffer
