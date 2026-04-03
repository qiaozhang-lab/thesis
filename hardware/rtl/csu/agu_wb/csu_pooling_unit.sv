/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 10:26:12
 * @LastEditTime: 2026-04-02 19:17:56
 * @LastEditors: Qiao Zhang
 * @Description: 2x2 Spatial Pooling Unit (Max/Average Downsampling).
 *
 *               --- Architectural Overview ---
 *               This module performs 2x2 spatial downsampling on the output feature
 *               map (OFMap) drained from the systolic array. It bridges the
 *               'ofmap_buffer' and the 'External Write-Back AGU'.
 *
 *               --- Pooling Strategy (2-Step Reduction) ---
 *               1. Horizontal (1x2): Performed in parallel within a single cycle
 *                  across the 16-bank wide row vector (16 pixels -> 8 pooled values).
 *               2. Vertical (2x1): Performed sequentially across two temporal
 *                  tiles (Row Y and Row Y+1).
 *
 *               --- Storage & Throughput ---
 *               - Line Buffer: Internal registers store 16 Output Channels (OC)
 *                 of intermediate horizontal results (Even Rows) to be
 *                 accumulated with the subsequent Odd Row.
 *               - Processing Latency: 16 cycles per 16x16 tile (1 cycle per OC).
 *
 * @FilePath: /thesis/hardware/rtl/csu/csu_pooling_unit.sv
 */

/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01
 * @Description: Dynamic 2x2 Spatial Pooling Unit (Max/Average).
 *               - 支持动态 Tile 尺寸，复用 activate_row (OC数) 和 activate_col (输出宽度)。
 *               - 自动屏蔽无效列和通道，防止垃圾数据污染特征图。
 * @FilePath: /thesis/hardware/rtl/csu/csu_pooling_unit.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_pooling_unit (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Control & Parameter Interface (From Top FSM & RegFile)
    // ====================================================================
    input  logic                        pool_start_i,
    input  logic                        is_odd_row_i,
    input  logic                        pool_type_i,    // 0: MAX, 1: AVERAGE

    // 【新增】：动态边界参数
    input  logic [15:0]                 activate_row_i, // 实际需要处理的有效 OC 数 (Max: 16)
    input  logic [15:0]                 activate_col_i, // 池化后实际有效的水平像素数 (Max: 8)

    // ====================================================================
    // 2. OFMap Buffer Interface (Source)
    // ====================================================================
    output logic                        buf_rd_en_o,
    output logic [3:0]                  buf_rd_addr_o,
    input  logic signed[BYTE_W-1:0]    buf_rd_data_i [BANK_NUM_W],

    // ====================================================================
    // 3. Export Interface (Destination)
    // ====================================================================
    output logic                        pool_to_ext_req_o,
    output logic                        pool_out_valid_o,
    output logic signed [BYTE_W-1:0]    pool_out_data_o [8],
    output logic [3:0]                  pool_out_oc_idx_o,
    output logic                        pool_done_o
);

    logic signed[BYTE_W-1:0] line_buf [16][8];
    typedef enum logic [1:0] {IDLE, PROCESS, DONE} state_t;
    state_t state_q, state_d;
    logic [3:0] oc_cnt;

    // ====================================================================
    // A. 动态水平池化运算 (1x2 归约，带有边界屏蔽)
    // ====================================================================
    logic signed [BYTE_W-1:0] h_pooled [8];
    always_comb begin
        for (int i = 0; i < 8; i++) begin
            // 【关键】：只有在有效宽度内的像素才进行真正的池化比较
            // 注意这里 i 是整数，与 activate_col_i 比较时会自动推断位宽，极其安全
            if (i < (32)'(activate_col_i)) begin
                if (pool_type_i == 1'b0) // MAX
                    h_pooled[i] = (buf_rd_data_i[2*i] > buf_rd_data_i[2*i+1]) ?
                                   buf_rd_data_i[2*i] : buf_rd_data_i[2*i+1];
                else                     // AVERAGE
                    h_pooled[i] = (buf_rd_data_i[2*i] + buf_rd_data_i[2*i+1]) >>> 1;
            end else begin
                h_pooled[i] = '0; // 越界部分强制置零
            end
        end
    end

    // ====================================================================
    // B. FSM 与动态通道截断 (控制 Vertical 边界)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            state_q <= IDLE;
            oc_cnt  <= '0;
        end else begin
            state_q <= state_d;
            if (pool_start_i) begin
                oc_cnt <= '0;
            end else if (state_q == PROCESS) begin
                oc_cnt <= oc_cnt + 4'd1;
            end
        end
    end

    always_comb begin
        state_d           = state_q;
        buf_rd_en_o       = 1'b0;
        buf_rd_addr_o     = oc_cnt;
        pool_to_ext_req_o = 1'b0;
        pool_done_o       = 1'b0;

        case (state_q)
            IDLE: begin
                if (pool_start_i) state_d = PROCESS;
            end
            PROCESS: begin
                buf_rd_en_o = 1'b1;
                // 【关键】：动态截止条件。16通道时 16[3:0]-1 = 15; 6通道时 6[3:0]-1 = 5。完美匹配！
                if (oc_cnt == activate_row_i[3:0] - 4'd1) state_d = DONE;
            end
            DONE: begin
                pool_done_o = 1'b1;
                if (is_odd_row_i) pool_to_ext_req_o = 1'b1;
                state_d = IDLE;
            end
            default: state_d = IDLE;
        endcase
    end

    // ====================================================================
    // C. 动态垂直整合 (2x1 归约)
    // ====================================================================
    // 【修复新增】：增加读延迟对齐流水线寄存器
    logic process_q;
    logic[3:0] oc_cnt_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            process_q <= 1'b0;
            oc_cnt_q  <= '0;
        end else begin
            process_q <= (state_q == PROCESS);
            oc_cnt_q  <= oc_cnt;
        end
    end

    // ====================================================================
    // 修复前:
    // always_ff @(posedge clk_i) begin
    //     if (process_q) begin ...
    // ====================================================================

    // 修复后: 强制添加强同步复位，抹除上电 X 态
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            // 彻底清空 Line Buffer
            for (int i = 0; i < 16; i++) begin
                for (int j = 0; j < 8; j++) begin
                    line_buf[i][j] <= '0;
                end
            end
            // 彻底清空 Output Buffer
            for (int i = 0; i < 8; i++) begin
                pool_out_data_o[i] <= '0;
            end
        end else if (process_q) begin
            if (!is_odd_row_i) begin
                line_buf[oc_cnt_q] <= h_pooled;
            end else begin
                for (int i = 0; i < 8; i++) begin
                    if (i < (32)'(activate_col_i)) begin
                        if (pool_type_i == 1'b0) // MAX
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] > h_pooled[i]) ?
                                                   line_buf[oc_cnt_q][i] : h_pooled[i];
                        else                     // AVERAGE
                            pool_out_data_o[i] <= (line_buf[oc_cnt_q][i] + h_pooled[i]) >>> 1;
                    end else begin
                        pool_out_data_o[i] <= '0;
                    end
                end
            end
        end
    end

    logic pool_valid_q;
    logic [3:0] pool_oc_idx_q;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            pool_valid_q  <= 1'b0;
            pool_oc_idx_q <= '0;
        end else begin
            // 【修复更改】：与流水线的执行状态 process_q 严格绑定
            pool_valid_q  <= process_q && is_odd_row_i;
            pool_oc_idx_q <= oc_cnt_q;
        end
    end

    assign pool_out_valid_o  = pool_valid_q;
    assign pool_out_oc_idx_o = pool_oc_idx_q;

endmodule : csu_pooling_unit
