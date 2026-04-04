/**
 * @Author: Qiao Zhang
 * @Description: Level-3 Write-Back Address Generation Unit (WB-AGU to DMA).
 *               - Completely rewritten to support Multi-Burst logic for Pooling.
 *               - Eliminated redundant col_cnt. Export is exactly 1 ROW per cycle.
 *               - Solved the 1-cycle pipeline delay to prevent duplicated Row 0.
 */
`timescale 1ns/1ps
`include "def_basic.sv"

module csu_wb_agu_to_ext (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,
    input  logic                        task_start_i, //[新增] 全局任务启动脉冲，用于清零全局地址
    input  logic                        burst_req_i,  //[新增] 触发一次导出
    input  logic [4:0]                  burst_len_i,  // [新增] 每次导出几行 (池化为1, 直通为activate_row)
    input  logic [WORD_W-1:0]           wb_ext_saddr_i,
    input  logic [WORD_W-1:0]           wb_ext_lstride_i,
    input  logic                        dma_ready_i,
    output logic                        dma_valid_o,
    output logic [WORD_W-1:0]           dma_addr_o,

    output logic                        buf_rd_en_o,
    output logic [3:0]                  buf_rd_addr_o,
    output logic                        agu_ext_done_o
);

    typedef enum logic[1:0] {IDLE, FETCH} state_t;
    state_t state_q, state_d;

    logic [15:0] global_row_cnt; // [核心] 跨越多次 Burst 持续累加的全局行计数器
    logic [4:0]  rd_addr_q;      // 单次 Burst 内的 SRAM 读取指针
    logic [4:0]  out_cnt_q;      // 单次 Burst 内已成功送入 DMA 的计数
    logic        valid_q;        // 标记 SRAM 吐出的数据是否已就绪

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q        <= IDLE;
            global_row_cnt <= '0;
            rd_addr_q      <= '0;
            out_cnt_q      <= '0;
            valid_q        <= 1'b0;
        end else begin
            state_q <= state_d;

            if (task_start_i) begin
                // 只有全局 Task Start 才能清零全局地址
                global_row_cnt <= '0;
                rd_addr_q      <= '0;
                out_cnt_q      <= '0;
                valid_q        <= 1'b0;
            end else if (state_q == IDLE && burst_req_i) begin
                // 每次发起新的 Burst 请求，重置局部指针
                rd_addr_q <= '0;
                out_cnt_q <= '0;
                valid_q   <= 1'b0;
            end else if (state_q == FETCH) begin
                // 1. 数据成功被 DMA 取走
                if (dma_valid_o && dma_ready_i) begin
                    out_cnt_q      <= out_cnt_q + 5'd1;
                    global_row_cnt <= global_row_cnt + 16'd1; // 全局地址推进一步
                end

                // 2. 发出了 SRAM 读请求
                if (buf_rd_en_o) begin
                    rd_addr_q <= rd_addr_q + 5'd1;
                end

                // 3. 维护有效标志 (1拍流水线延迟)
                if (buf_rd_en_o) begin
                    valid_q <= 1'b1;
                end else if (dma_valid_o && dma_ready_i) begin
                    valid_q <= 1'b0;
                end
            end
        end
    end

    always_comb begin
        state_d        = state_q;
        buf_rd_en_o    = 1'b0;
        dma_valid_o    = valid_q;
        agu_ext_done_o = 1'b0;

        case (state_q)
            IDLE: begin
                // 注意：排除 task_start_i 本身的高电平，防止同时触发
                if (burst_req_i && !task_start_i) state_d = FETCH;
            end

            FETCH: begin
                // 发起预取：还没达到本次 Burst 长度，并且(总线数据被取空 或 本拍即将被取走)
                if (rd_addr_q < burst_len_i) begin
                    if (!valid_q || dma_ready_i) begin
                        buf_rd_en_o = 1'b1;
                    end
                end

                // 结束判定：本次 Burst 要求的数据量已全部成功送出
                if (out_cnt_q == burst_len_i) begin
                    agu_ext_done_o = 1'b1;
                    state_d        = IDLE;
                    dma_valid_o    = 1'b0;
                end
            end
            default: state_d = IDLE;
        endcase
    end

    // DMA 外部地址：用持续累加的全局行号 * Line Stride
    assign dma_addr_o    = wb_ext_saddr_i + (global_row_cnt * wb_ext_lstride_i);
    // SRAM 读取地址：只取局部指针的低 4 位
    assign buf_rd_addr_o = rd_addr_q[3:0];

endmodule
