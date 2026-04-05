/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 14:46:40
 * @LastEditTime: 2026-04-05 18:11:44
 * @LastEditors: Qiao Zhang
 * @Description: Control and Status Unit (CSU) Top-Level Integration.
 *        Acts as the primary orchestrator for the accelerator, managing
 *        configuration shadow registers, data fetch AGUs, compute FSM
 *        synchronization, and the result write-back pipeline.
 * @FilePath: /thesis/hardware/rtl/csu/csu_top.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_csu.sv"

module csu_top (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    // -------------------------------------------------------------------------
    // 1. Host Interface (CPU Register Access)
    // -------------------------------------------------------------------------
    input  logic                                cpu_we_i,
    input  logic [6:0]                          cpu_addr_i,
    input  logic [31:0]                         cpu_wdata_i,
    output logic [31:0]                         cpu_rdata_o,

    // -------------------------------------------------------------------------
    // 2. Global Architectural Parameters
    // -------------------------------------------------------------------------
    output logic [KERNEL_WIDTH-1:0]             kernel_w_o,
    output logic [KERNEL_WIDTH-1:0]             kernel_h_o,
    output logic                                is_multi_ic_o,

    // -------------------------------------------------------------------------
    // 3. Compute Engine Interface (To Compute Top)
    // -------------------------------------------------------------------------
    output logic                                compute_preload_o,
    output logic                                compute_drain_o,
    output logic                                fc_mode_o,
    output logic [BYTE_W-1:0]                   shift_num_o,

    input  logic                                compute_win_done_i,
    input  logic                                compute_final_valid_i,
    input  logic signed [BYTE_W-1:0]            compute_final_data_i [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 4. L2 Global Buffer Interfaces (IFMap, Weight, Bias, OFMap)
    // -------------------------------------------------------------------------
    // L2 IFMap
    output logic                                csu_l2_ifmap_rd_en_o,
    output logic [L2_IFMAP_AW-1:0]              csu_l2_ifmap_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            l2_ifmap_data_i [L2_IFMAP_BANK],
    output logic                                csu_ifmap_sel_o,
    output logic [L2_IFMAP_BANK-1:0]            csu_ifmap_col_mask_o,

    // L2 Weight
    output logic                                csu_l2_wgt_rd_en_o,
    output logic [L2_WEIGHT_AW-1:0]             csu_l2_wgt_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            l2_wgt_data_i [L2_WEIGHT_BANK],
    output logic                                csu_wgt_sel_o,
    output logic [L2_WEIGHT_BANK-1:0]           csu_wgt_row_mask_o,

    // L2 Bias
    output logic                                csu_l2_bias_rd_en_o,
    output logic [L2_BIAS_AW-1:0]               csu_l2_bias_rd_addr_o,
    output logic                                csu_bias_sel_o,
    input  logic signed [WORD_W-1:0]            l2_bias_data_i [L2_BIAS_BANK],

    // L2 OFMap (Scratchpad for result normalization)
    output logic                                csu_ofmap_pp_sel_o,
    output logic [BANK_NUM_W-1:0]               csu_wb_col_mask_o,
    output logic                                csu_ofmap_wr_en_o,
    output logic [3:0]                          csu_ofmap_wr_addr_o,
    output logic signed [BYTE_W-1:0]            csu_ofmap_wr_data_o [BANK_NUM_W],
    output logic                                csu_ofmap_rd_en_o,
    output logic [3:0]                          csu_ofmap_rd_addr_o,
    input  logic signed [BYTE_W-1:0]            ofmap_rd_data_i [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 5. System DMA Write-Back Interface (To DRAM)
    // -------------------------------------------------------------------------
    input  logic                                dma_ext_ready_i,
    output logic                                dma_ext_valid_o,
    output logic [WORD_W-1:0]                   dma_ext_addr_o,
    output logic signed [BYTE_W-1:0]            dma_ext_wdata_o [BANK_NUM_W],

    // -------------------------------------------------------------------------
    // 6. L1 Memory Handshake & Status Signals
    // -------------------------------------------------------------------------
    output logic                                l1_ifmap_pop_o,
    output logic                                l1_ifmap_reload_o,
    input  logic                                l1_ifmap_empty_i,
    input  logic                                l1_ifmap_almost_full_i,
    input  logic                                conv_row_has_fed_i,
    input  logic                                conv_win_has_fed_i,
    output logic [HALFWORD_W-1:0]               csu_l1_ifmap_mask_o,

    output logic                                l1_wgt_pop_o,
    output logic                                l1_wgt_reload_o,
    input  logic                                l1_wgt_empty_i,
    input  logic                                l1_wgt_almost_full_i,

    output logic                                l1_bias_pop_o,
    input  logic                                l1_bias_empty_i,
    input  logic                                l1_bias_full_i,

    output logic                                irq_o // Interrupt Request on task completion
);

    // -------------------------------------------------------------------------
    // Internal Control Signals
    // -------------------------------------------------------------------------
    csu_cfg_t                   cfg;
    logic                       start_pulse, update_active;
    logic                       hw_busy, tile_done_pulse, layer_done_pulse;
    logic [15:0]                compute_cnt_q, tile_cnt_q, ic_cnt_q;
    logic                       regfile_switch_en;

    // AGU Status and Barriers
    logic                       agu_ifmap_switch_ready, agu_wgt_switch_ready;
    logic                       agu_ifmap_done, agu_wgt_done, bias_fetch_done;
    logic                       ctrl_switch_pulse;
    logic                       ic_fetch_done_ifmap, ic_fetch_done_wgt;

    // Write-Back Pipeline Flow
    logic                       wb_to_buf_start, wb_to_buf_done;
    logic                       pool_start, pool_done, pool_to_ext_req;
    logic                       pool_valid_w, pool_is_odd_row, pool_odd_toggle;
    logic [3:0]                 pool_oc_idx;
    logic signed [BYTE_W-1:0]   pool_out_data_w [8];

    logic                       ext_start, ext_done;
    logic [3:0]                 wb_buf_addr;
    logic                       wb_buf_en;
    logic                       pool_rd_en, ext_buf_rd_en;
    logic [3:0]                 pool_buf_rd_addr, ext_rd_addr;
    logic                       l1_bias_push_w;

    logic                       internal_row_start;
    logic                       agu_start;
    logic                       update_active_q;

    // -------------------------------------------------------------------------
    // L1 Dynamic Mask Generation (Thermometer Code)
    // -------------------------------------------------------------------------
    // Symmetrically maps the active column count to the systolic array mask.
    logic [15:0] auto_l1_col_mask;
    always_comb begin : thermometer_mask
        auto_l1_col_mask = '0;
        for (int i = 0; i < 16; i++) begin
            if (16'(i) < (cfg.activate_col << 1)) begin
                auto_l1_col_mask[i] = 1'b1;
            end
        end
    end : thermometer_mask

    assign csu_l1_ifmap_mask_o = auto_l1_col_mask;

    // Pulse generation for configuration updates
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) update_active_q <= 1'b0;
        else                update_active_q <= update_active;
    end

    assign start_pulse = update_active_q && cfg.gctrl[0];

    // Static parameter mappings
    assign fc_mode_o   = cfg.gctrl[1];
    assign shift_num_o = 8'd8; // Default fixed-point shift value

    // -------------------------------------------------------------------------
    // Memory Interface Routing
    // -------------------------------------------------------------------------
    assign csu_ifmap_sel_o      = cfg.ifmap_sel[0];
    assign csu_ifmap_col_mask_o = cfg.col_mask;
    assign csu_wgt_sel_o        = cfg.ifmap_sel[1];
    assign csu_wgt_row_mask_o   = cfg.row_mask;
    assign csu_bias_sel_o       = cfg.bias_sel;
    assign csu_ofmap_pp_sel_o   = pool_odd_toggle;
    assign csu_wb_col_mask_o    = cfg.col_mask[15:0];
    assign kernel_w_o           = cfg.k_w[KERNEL_WIDTH-1:0];
    assign kernel_h_o           = cfg.k_h[KERNEL_WIDTH-1:0];
    assign is_multi_ic_o        = cfg.gctrl[3];

    // -------------------------------------------------------------------------
    // Address Generation Units (Fetch Path)
    // -------------------------------------------------------------------------
    csu_agu_ifmap u_agu_ifmap (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .start_pulse_i                  (agu_start),
        .ifmap_base_addr_i              (cfg.ifmap_base[L2_IFMAP_AW-1:0]),
        .k_h_i                          (cfg.k_h),
        .fc_len_i                       (cfg.fc_len),
        .fc_mode_i                      (cfg.gctrl[1]),
        .ic_num_i                       (cfg.ic_num),
        .is_multi_ic_i                  (cfg.gctrl[3]),
        .l1_ifmap_almost_full_i         (l1_ifmap_almost_full_i),
        .ctrl_switch_pulse_i            (ctrl_switch_pulse),
        .agu_switch_ready_o             (agu_ifmap_switch_ready),
        .ic_fetch_done_o                (ic_fetch_done_ifmap),
        .agu_ifmap_done_o               (agu_ifmap_done),
        .l2_ifmap_rd_en_o               (csu_l2_ifmap_rd_en_o),
        .l2_ifmap_addr_o                (csu_l2_ifmap_rd_addr_o),
        .compute_cnt_i                  (compute_cnt_q)
    );

    csu_agu_weight u_agu_wgt (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .start_pulse_i                  (agu_start),
        .is_multi_ic_i                  (cfg.gctrl[3]),
        .wgt_base_addr_i                (cfg.wgt_base[L2_WEIGHT_AW-1:0]),
        .win_fetch_len_i                (cfg.win_fetch_len[15:0]),
        .ic_num_i                       (cfg.ic_num),
        .ctrl_switch_pulse_i            (ctrl_switch_pulse),
        .l1_wgt_almost_full_i           (l1_wgt_almost_full_i),
        .ic_fetch_done_o                (ic_fetch_done_wgt),
        .agu_switch_ready_o             (agu_wgt_switch_ready),
        .agu_wgt_done_o                 (agu_wgt_done),
        .l2_wgt_rd_en_o                 (csu_l2_wgt_rd_en_o),
        .l2_wgt_addr_o                  (csu_l2_wgt_rd_addr_o)
    );

    csu_agu_bias u_agu_bias (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .reg_bias_base_addr_i           (cfg.bias_base[L2_BIAS_AW-1:0]),
        .bias_fetch_start_i             (agu_start),
        .bias_fetch_done_o              (bias_fetch_done),
        .agu_l2_bias_rd_en_o            (csu_l2_bias_rd_en_o),
        .agu_l2_bias_rd_addr_o          (csu_l2_bias_rd_addr_o),
        .agu_l1_bias_push_o             (l1_bias_push_w),
        .l1_bias_full_i                 (l1_bias_full_i)
    );

    // -------------------------------------------------------------------------
    // Main Orchestration FSM
    // -------------------------------------------------------------------------
    csu_main_fsm u_fsm (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .start_pulse_i                  (start_pulse),
        .fc_mode_i                      (cfg.gctrl[1]),
        .fc_cycles_num_i                (cfg.fc_len),
        .kernel_w_i                     (cfg.k_w[2:0]),
        .kernel_h_i                     (cfg.k_h[2:0]),
        .is_multi_input_channels_i      (cfg.gctrl[3]),
        .conv_multi_win_num_i           (cfg.ic_num[7:0]),
        .is_last_layer_compute_i        (compute_cnt_q == cfg.compute_num - 1'b1),
        .agu_switch_ready_i             (agu_ifmap_switch_ready && agu_wgt_switch_ready),
        .ctrl_switch_pulse_o            (ctrl_switch_pulse),
        .reg_switch_en_o                (regfile_switch_en),
        .l1_bias_empty_i                (l1_bias_empty_i),
        .l1_bias_full_i                 (l1_bias_full_i),
        .l1_bias_pop_o                  (l1_bias_pop_o),
        .l1_weight_empty_i              (l1_wgt_empty_i),
        .l1_weight_pop_o                (l1_wgt_pop_o),
        .l1_weight_reload_o             (l1_wgt_reload_o),
        .l1_ifmap_empty_i               (l1_ifmap_empty_i),
        .l1_ifmap_pop_o                 (l1_ifmap_pop_o),
        .l1_ifmap_reload_o              (l1_ifmap_reload_o),
        .conv_row_has_fed_i             (conv_row_has_fed_i),
        .conv_win_has_fed_i             (conv_win_has_fed_i),
        .compute_preload_o              (compute_preload_o),
        .compute_drain_o                (compute_drain_o),
        .compute_win_done_o             (),
        .compute_wb_start_o             (wb_to_buf_start),
        .compute_wb_done_i              (wb_to_buf_done),
        .busy_o                         (hw_busy)
    );

    // -------------------------------------------------------------------------
    // Write-Back Pipeline: Stage 1 (Compute Array to L2 Buffer)
    // -------------------------------------------------------------------------
    csu_wb_agu_to_buf u_wb_to_buf (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .start_pulse_i                  (wb_to_buf_start),
        .tile_h_i                       (cfg.tile_h[3:0]),
        .final_valid_i                  (compute_final_valid_i),
        .buf_wr_en_o                    (csu_ofmap_wr_en_o),
        .buf_addr_o                     (csu_ofmap_wr_addr_o),
        .agu_buf_done_o                 (wb_to_buf_done)
    );

    assign csu_ofmap_wr_data_o = compute_final_data_i;

    // -------------------------------------------------------------------------
    // Write-Back Pipeline: Stage 2 (Pooling)
    // -------------------------------------------------------------------------
    csu_pooling_unit u_pool (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .pool_start_i                   (wb_to_buf_done && cfg.gctrl[4]),
        .is_odd_row_i                   (pool_is_odd_row),
        .pool_type_i                    (cfg.gctrl[6]),
        .activate_row_i                 (cfg.activate_row),
        .activate_col_i                 (cfg.activate_col),
        .buf_rd_en_o                    (pool_rd_en),
        .buf_rd_addr_o                  (pool_buf_rd_addr),
        .buf_rd_data_i                  (ofmap_rd_data_i),
        .pool_to_ext_req_o              (pool_to_ext_req),
        .pool_out_valid_o               (pool_valid_w),
        .pool_out_data_o                (pool_out_data_w),
        .pool_out_oc_idx_o              (pool_oc_idx),
        .pool_done_o                    (pool_done)
    );

    // -------------------------------------------------------------------------
    // Write-Back Pipeline: Stage 3 (External DRAM Export)
    // -------------------------------------------------------------------------
    assign ext_start = cfg.gctrl[4] ? pool_to_ext_req : wb_to_buf_done;

    logic [4:0] ext_burst_len;
    // Pooling writes 1 row per burst; non-pooling writes the entire activate_row
    assign ext_burst_len = cfg.gctrl[4] ? 5'd1 :
                           (cfg.activate_row == 0 ? 5'd16 : 5'(cfg.activate_row));

    csu_wb_agu_to_ext u_wb_ext (
        .clk_i                          (clk_i),
        .rst_async_n_i                  (rst_async_n_i),
        .task_start_i                   (start_pulse),
        .burst_req_i                    (ext_start),
        .burst_len_i                    (ext_burst_len),
        .wb_ext_saddr_i                 (cfg.wb_ext_saddr),
        .wb_ext_lstride_i               (cfg.wb_ext_lstride),
        .dma_ready_i                    (dma_ext_ready_i),
        .dma_valid_o                    (dma_ext_valid_o),
        .dma_addr_o                     (dma_ext_addr_o),
        .buf_rd_en_o                    (ext_buf_rd_en),
        .buf_rd_addr_o                  (ext_rd_addr),
        .agu_ext_done_o                 (ext_done)
    );

    // Shared read access logic for OFMap buffer (Pooling has priority)
    assign csu_ofmap_rd_en_o   = pool_rd_en || ext_buf_rd_en;
    assign csu_ofmap_rd_addr_o = pool_rd_en ? pool_buf_rd_addr : ext_rd_addr;

    // -------------------------------------------------------------------------
    // Export Tracker and Hardware Busy Locking
    // -------------------------------------------------------------------------
    logic [15:0] ext_cnt_q;
    logic [15:0] expected_ext_num;
    logic        all_ext_done;
    logic        ext_busy_q;

    assign expected_ext_num = cfg.gctrl[4] ? {1'b0, cfg.compute_num[15:1]} : cfg.compute_num;
    assign all_ext_done     = (expected_ext_num == 0) ? pool_done :
                              (ext_done && (ext_cnt_q == expected_ext_num - 1'b1));

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : export_tracking
        if (!rst_async_n_i) begin
            ext_cnt_q  <= '0;
            ext_busy_q <= 1'b0;
        end else begin
            if (start_pulse) begin
                ext_cnt_q  <= '0;
                ext_busy_q <= 1'b1;
            end else if (all_ext_done) begin
                ext_busy_q <= 1'b0;
            end else if (ext_done) begin
                ext_cnt_q <= ext_cnt_q + 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Task Tracking & Interrupt Control
    // -------------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : task_counters
        if (!rst_async_n_i) begin
            {compute_cnt_q, tile_cnt_q, ic_cnt_q} <= '0;
            {layer_done_pulse, tile_done_pulse}   <= '0;
        end else begin
            layer_done_pulse <= 1'b0;
            tile_done_pulse  <= 1'b0;
            if (start_pulse) begin
                compute_cnt_q <= '0;
                ic_cnt_q      <= '0;
                if (tile_cnt_q >= cfg.tile_num) tile_cnt_q <= '0;
            end else begin
                if (wb_to_buf_done) begin
                    compute_cnt_q <= (compute_cnt_q == cfg.compute_num - 1'b1) ? '0 : compute_cnt_q + 1'b1;
                end
                if (all_ext_done) begin
                    tile_done_pulse <= 1'b1;
                    if (tile_cnt_q == cfg.tile_num - 1'b1) layer_done_pulse <= 1'b1;
                    tile_cnt_q <= tile_cnt_q + 1'b1;
                end
                if (ctrl_switch_pulse) ic_cnt_q <= ic_cnt_q + 1'b1;
            end
        end
    end : task_counters

    // -------------------------------------------------------------------------
    // Control Helper Logic
    // -------------------------------------------------------------------------
    // AGU Auto-Looping: Re-triggers fetch for the next row once the current one is written back
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : agu_auto_loop
        if (!rst_async_n_i) internal_row_start <= 1'b0;
        else if (wb_to_buf_done && compute_cnt_q < cfg.compute_num - 1'b1)
            internal_row_start <= 1'b1;
        else
            internal_row_start <= 1'b0;
    end : agu_auto_loop

    assign agu_start = start_pulse | internal_row_start;

    // Ping-Pong Switching: Toggles buffer polarity for OFMap scratchpad
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : pool_switch
        if (!rst_async_n_i) pool_odd_toggle <= 1'b0;
        else if (wb_to_buf_done) pool_odd_toggle <= ~pool_odd_toggle;
    end : pool_switch

    assign pool_is_odd_row = ~pool_odd_toggle;

    // Dynamic Write-Back Multiplexer
    always_comb begin : output_mux
        for (int i = 0; i < BANK_NUM_W; i++) dma_ext_wdata_o[i] = '0;
        if (cfg.gctrl[4]) begin // POOL_EN = 1
            for (int i = 0; i < 8; i++) begin
                if (i < (32)'(cfg.activate_col)) dma_ext_wdata_o[i] = pool_out_data_w[i];
            end
        end else begin // POOL_EN = 0
            for (int i = 0; i < 16; i++) begin
                if (i < (32)'(cfg.activate_col)) dma_ext_wdata_o[i] = ofmap_rd_data_i[i];
            end
        end
    end : output_mux

    assign irq_o = tile_done_pulse | layer_done_pulse;

    // -------------------------------------------------------------------------
    // 7. Register File (CSRs)
    // -------------------------------------------------------------------------
    csu_regfile u_regfile (
        .clk_i                      (clk_i),
        .rst_async_n_i              (rst_async_n_i),
        .cpu_we_i                   (cpu_we_i),
        .cpu_addr_i                 (cpu_addr_i),
        .cpu_wdata_i                (cpu_wdata_i),
        .cpu_rdata_o                (cpu_rdata_o),
        .task_switch_en_i           (regfile_switch_en),
        .hw_busy_i                  (hw_busy | ext_busy_q),
        .hw_tile_cnt_i              (tile_cnt_q),
        .hw_compute_cnt_i           (compute_cnt_q),
        .hw_ic_cnt_i                (ic_cnt_q),
        .hw_tile_done_i             (tile_done_pulse),
        .hw_layer_done_i            (layer_done_pulse),
        .update_active_o            (update_active),
        .active_cfg_o               (cfg)
    );

endmodule : csu_top
