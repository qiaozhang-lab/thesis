/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-31 15:24:10
 * @LastEditTime: 2026-04-03 12:40:37
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_weight_buffer.sv
 */
/**
 * @Author: Qiao Zhang
 * @Description:
 *   L2 Weight Buffer.
 *   - 增加 X 态防抖兜底，严格控制读写互斥。
 */
`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_weight_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    input  logic                                pingpong_sel_i,
    input  logic[L2_WEIGHT_BANK-1:0]           row_mask_i,

    input  logic                                dma_wgt_valid_i,
    input  logic[L2_WEIGHT_AW-1:0]             dma_wgt_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wgt_data_i[L2_WEIGHT_BANK],

    input  logic                                agu_wgt_rd_en_i,
    input  logic [L2_WEIGHT_AW-1:0]             agu_wgt_addr_i,

    output logic                                l2_weight_valid_o,
    output logic[L2_WEIGHT_BANK-1:0]           l2_weight_we_o,
    output logic signed [BYTE_W-1:0]            l2_weight_data_o[L2_WEIGHT_BANK]
);

    logic signed [BYTE_W-1:0] ping_ram[L2_WEIGHT_BANK][L2_WEIGHT_DEPTH];
    logic signed[BYTE_W-1:0] pong_ram [L2_WEIGHT_BANK][L2_WEIGHT_DEPTH];

    // ====================================================================
    // B. Write Path Logic: (DMA 加载端)
    // ====================================================================
    always_ff @(posedge clk_i) begin : write_logic
        if (dma_wgt_valid_i) begin
            for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                // 使用标准 == (可综合)
                // 仿真逻辑：如果 sel 为 X 或 0，均进入 else 分支写入 pong_ram
                if (pingpong_sel_i == 1'b1) begin
                    ping_ram[b][dma_wgt_addr_i] <= dma_wgt_data_i[b];
                end else begin
                    pong_ram[b][dma_wgt_addr_i] <= dma_wgt_data_i[b];
                end
            end
        end
    end : write_logic

    // ====================================================================
    // C. Read Path Logic: (AGU 计算读取端)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : read_logic
        if (!rst_async_n_i) begin
            l2_weight_valid_o <= 1'b0;
            l2_weight_we_o    <= '0;
            for (int b = 0; b < L2_WEIGHT_BANK; b++) l2_weight_data_o[b] <= '0;
        end else begin
            l2_weight_valid_o <= agu_wgt_rd_en_i;
            if (agu_wgt_rd_en_i) begin
                l2_weight_we_o <= row_mask_i;
                for (int b = 0; b < L2_WEIGHT_BANK; b++) begin
                    if (row_mask_i[b]) begin
                        // 逻辑需与写路径严格对称：DMA写Ping时，计算读Pong
                        if (pingpong_sel_i == 1'b1)
                            l2_weight_data_o[b] <= pong_ram[b][agu_wgt_addr_i];
                        else
                            l2_weight_data_o[b] <= ping_ram[b][agu_wgt_addr_i];
                    end else begin
                        l2_weight_data_o[b] <= '0;
                    end
                end
            end else begin
                l2_weight_we_o <= '0;
            end
        end
    end : read_logic

endmodule : l2memory_weight_buffer
