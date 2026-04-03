/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-29
 * @Description: CSU for synchronizing L1 Memory and Compute Unit
 *               - Fixed SystemVerilog static inline initialization trap causing deadlocks.
 *               - Hardened arithmetic bit-widths to prevent silent truncation.
 * @FilePath: /thesis/hardware/rtl/csu/ctrl/csu_l1_sync_ctrl.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module csu_l1_sync_ctrl (
    input   logic                       clk_i,
    input   logic                       rst_async_n_i,
    input   logic                       start_pulse_i,
    input   logic                       fc_mode_i,
    input   logic [WORD_W-1:0]          fc_cycles_num_i,
    input   logic [KERNEL_WIDTH-1:0]    kernel_w_i,
    input   logic [KERNEL_WIDTH-1:0]    kernel_h_i,
    input   logic                       is_multi_input_channels_i,
    input   logic [BYTE_W-1:0]          conv_multi_win_num_i,
    input   logic                       is_last_layer_compute_i,
    input   logic                       agu_switch_ready_i,
    output  logic                       ctrl_switch_pulse_o,
    output  logic                       reg_switch_en_o,

    input   logic                       l1_bias_empty_i,
    input   logic                       l1_bias_full_i,
    output  logic                       l1_bias_pop_o,

    input   logic                       l1_weight_empty_i,
    output  logic                       l1_weight_pop_o,
    output  logic                       l1_weight_reload_o,

    input   logic                       l1_ifmap_empty_i,
    output  logic                       l1_ifmap_pop_o,
    output  logic                       l1_ifmap_reload_o,
    input   logic                       conv_row_has_fed_i,
    input   logic                       conv_win_has_fed_i,

    output  logic                       compute_preload_o,
    output  logic                       compute_drain_o,
    output  logic                       compute_win_done_o,
    output  logic                       compute_wb_start_o,
    input   logic                       compute_wb_done_i,
    output  logic                       busy_o
);
    localparam logic [7:0] COMPUTE_DRAIN_NUM = 8'(BANK_NUM_H);
    localparam logic [7:0] PRELOAD_WAIT_NUM  = 8'(BANK_NUM_H);

    var logic                       conv_win_has_fed_latch;
    logic [7:0]                     more_cycles2win_num;
    logic [7:0]                     more_cycles2win_cnt;

    logic [7:0]                     preload_wait_cnt;
    logic                           preload_wait_done;

    logic [7:0]                     conv_multi_win_cnt;
    logic                           conv_multi_win_done;
    logic [WORD_W-1:0]              fc_cycles_cnt;
    logic                           fc_cycles_done;
    logic                           compute_drain_done;
    logic [7:0]                     compute_drain_cnt;

    logic                           next_ifmap_pop;

    typedef enum logic [2:0] {
        IDLE            = 3'd0,
        RELOAD          = 3'd1,
        WAIT_DATA       = 3'd2,
        PRELOAD_PULSE   = 3'd3,
        COMPUTE         = 3'd4,
        SWITCH          = 3'd5,
        DRAIN           = 3'd6,
        WB              = 3'd7
    } csu_l1ctrl_t;

    always_comb begin
        more_cycles2win_num = 8'(BANK_NUM_W) - 8'd1;
    end

    csu_l1ctrl_t state_curr, state_next;
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if(!rst_async_n_i) state_curr <= IDLE;
        else               state_curr <= state_next;
    end

    always_comb begin : next_state_logic
        state_next = state_curr;
        case (state_curr)
            IDLE            : if(start_pulse_i) state_next = RELOAD;
            RELOAD          : state_next = WAIT_DATA;
            WAIT_DATA       : if((!l1_bias_empty_i) && (!l1_weight_empty_i) && (!l1_ifmap_empty_i))
                                  state_next = PRELOAD_PULSE;
            PRELOAD_PULSE   : if(preload_wait_done) state_next = COMPUTE;
            COMPUTE         : begin
                                  if(fc_mode_i) begin
                                      if(fc_cycles_done) state_next = DRAIN;
                                  end else begin
                                      if(compute_win_done_o) begin
                                        if(is_multi_input_channels_i && (conv_multi_win_cnt < conv_multi_win_num_i - 1'b1))
                                            state_next = SWITCH;
                                        else
                                            state_next = DRAIN;
                                      end
                                  end
                              end
            SWITCH          : begin
                                    if(agu_switch_ready_i)    begin// Note: Must has at least conv_multi_win_num_i times l1_switch_done_i
                                        if(conv_multi_win_done)
                                            state_next  =  DRAIN;
                                        else
                                            state_next  =  COMPUTE;
                                    end
                              end
            DRAIN           : if(compute_drain_done) state_next = WB;
            WB              : if(compute_wb_done_i) begin
                                    if(is_last_layer_compute_i) state_next = IDLE;
                                    else
                                        // 【修复更改】：只有单通道非全连接时才回溯保留 FIFO 指针；3D 卷积强制 RELOAD 重置。
                                        if(!fc_mode_i && !is_multi_input_channels_i)
                                            state_next = WAIT_DATA;
                                        else
                                            state_next = RELOAD;
                              end
            default         : state_next = IDLE;
        endcase
    end

    always_comb begin : comb_output_logic
        preload_wait_done   = 1'b0;
        compute_preload_o   = 1'b0;
        l1_bias_pop_o       = 1'b0;
        l1_weight_pop_o     = 1'b0;
        l1_ifmap_pop_o      = 1'b0;
        l1_weight_reload_o  = 1'b0;
        l1_ifmap_reload_o   = 1'b0;
        conv_multi_win_done = 1'b0;
        compute_wb_start_o  = 1'b0;
        compute_win_done_o  = 1'b0;
        compute_drain_o     = 1'b0;
        fc_cycles_done      = 1'b0;
        compute_drain_done  = 1'b0;
        ctrl_switch_pulse_o = 1'b0;
        reg_switch_en_o     = 1'b0;

        case (state_curr)
            IDLE        :   reg_switch_en_o = 1'b1;
            RELOAD      :   begin
                                l1_weight_reload_o = 1'b1;
                                l1_ifmap_reload_o  = 1'b1;
                            end
            WAIT_DATA   :   reg_switch_en_o = 1'b1;
            PRELOAD_PULSE: begin
                compute_preload_o = (preload_wait_cnt == 8'd0) ? 1'b1 : 1'b0;
                l1_bias_pop_o     = (preload_wait_cnt == 8'd0) ? 1'b1 : 1'b0;
                if(preload_wait_cnt == PRELOAD_WAIT_NUM) preload_wait_done = 1'b1;
            end
            COMPUTE: begin
                if(fc_mode_i) begin
                    if (!l1_weight_empty_i && !l1_ifmap_empty_i) begin
                        l1_weight_pop_o = 1'b1;
                        l1_ifmap_pop_o  = 1'b1;
                    end
                    if(fc_cycles_cnt == (fc_cycles_num_i - 1'b1)) fc_cycles_done = 1'b1;
                end else begin
                    // Phase 2: Skew Engine draining (No more popping)
                    if (conv_win_has_fed_latch) begin
                        if(more_cycles2win_cnt == (more_cycles2win_num - 8'd1))
                            compute_win_done_o = 1'b1;
                    end else begin
                        // Phase 1: Active Popping
                        // [Bug Fix] Inlined the ifmap_ready logic directly into the condition to prevent
                        // the simulator from treating it as a time-zero static initialization block.
                        if (!l1_weight_empty_i && (next_ifmap_pop ? (!l1_ifmap_empty_i) : 1'b1)) begin
                            l1_weight_pop_o = 1'b1;
                            l1_ifmap_pop_o  = next_ifmap_pop;
                        end
                    end
                end
            end
            SWITCH: begin
                ctrl_switch_pulse_o = 1'b1;
                l1_weight_reload_o  = 1'b1;
                l1_ifmap_reload_o   = 1'b1;
                if(!fc_mode_i && conv_multi_win_cnt == (8'(conv_multi_win_num_i) - 8'd1))
                    conv_multi_win_done = 1'b1;
            end
            DRAIN: begin
                compute_drain_o = 1'b1;
                if(compute_drain_cnt == (COMPUTE_DRAIN_NUM - 8'd1)) begin
                    compute_drain_done = 1'b1;
                    compute_wb_start_o = 1'b1; // 在 DRAIN 的最后一拍产生单拍脉冲
                end
            end
            WB: ;
            default: ;
        endcase
    end

    // ====================================================================
    // FSM 时序逻辑与计数器管理 (具备多行循环自动清零能力)
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            preload_wait_cnt       <= '0;
            busy_o                 <= 1'b0;
            more_cycles2win_cnt    <= '0;
            conv_win_has_fed_latch <= 1'b0;
            conv_multi_win_cnt     <= '0;
            fc_cycles_cnt          <= '0;
            compute_drain_cnt      <= '0;
            next_ifmap_pop         <= 1'b1;
        end else begin
            // ----------------------------------------------------
            // 【核心修复】状态隔离：只要不在对应状态，立刻清零残留状态
            // ----------------------------------------------------
            if (state_curr != COMPUTE) begin
                fc_cycles_cnt           <= '0;
                more_cycles2win_cnt     <= '0;
                conv_win_has_fed_latch  <= 1'b0;
                next_ifmap_pop          <= 1'b1; //[修复] 确保下一次计算首拍必定 Pop
            end

            if (state_curr != PRELOAD_PULSE) begin
                preload_wait_cnt       <= '0;   // [修复] 确保下一次 Preload 重新计数
            end

            if (state_curr != DRAIN) begin
                compute_drain_cnt      <= '0;   // [修复] 确保下一次 Drain 重新排液
            end

            if (state_curr == DRAIN || state_curr == IDLE) begin
                conv_multi_win_cnt <= '0;
            end

            // ----------------------------------------------------
            // 正常状态累加逻辑
            // ----------------------------------------------------
            case (state_curr)
                IDLE: begin
                    busy_o <= 1'b0;
                end
                RELOAD: begin
                    busy_o <= 1'b1;
                end
                WAIT_DATA: begin
                    busy_o <= 1'b1;
                end
                PRELOAD_PULSE: begin
                    preload_wait_cnt <= preload_wait_cnt + 8'd1;
                end
                COMPUTE: begin
                    if (!fc_mode_i) begin
                        if (conv_win_has_fed_i || conv_win_has_fed_latch) begin
                            conv_win_has_fed_latch <= 1'b1;
                            more_cycles2win_cnt    <= more_cycles2win_cnt + 8'd1;
                        end else begin
                            if (conv_row_has_fed_i)   next_ifmap_pop <= 1'b1;
                            else if (l1_ifmap_pop_o)  next_ifmap_pop <= 1'b0;
                        end
                    end else begin
                        if (!l1_weight_empty_i && !l1_ifmap_empty_i)
                            fc_cycles_cnt <= fc_cycles_cnt + 1'b1;
                    end
                end
                SWITCH: begin
                        if(agu_switch_ready_i)
                            conv_multi_win_cnt <= conv_multi_win_cnt + 1'b1 ;
                        end
                DRAIN: begin
                    compute_drain_cnt  <= compute_drain_cnt + 8'd1;
                end
                default: ;
            endcase
        end
    end
endmodule
