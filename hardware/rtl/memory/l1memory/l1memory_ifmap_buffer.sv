/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 18:22:01
 * @LastEditTime: 2026-04-05 14:18:03
 * @LastEditors: Qiao Zhang
 * @Description: L1 Input Feature Map (IFMap) Buffer & Wavefront Generator.
 *
 *               ================ Architecture Overview ================
 *               This module bridges the L2 SRAM and the Compute Array (Systolic Array),
 *               handling the complex data-formatting requirements of 2D Convolutions
 *               and Fully Connected (FC) layers.
 *
 *               Key Subsystems:
 *               1. FWFT Elastic FIFO:
 *                  - Buffers wide memory fetches from L2 to hide SRAM read latency.
 *                  - Supports precise "pointer backtracking". In CNNs, sliding windows
 *                    overlap, so the same data row must be read multiple times.
 *               2. Serializing FSM (Shift Register):
 *                  - L2 provides a wide vector (e.g., 16 pixels + padding).
 *                  - The FSM shifts this vector horizontally by 1 element per cycle,
 *                    creating the KxK sliding window effect in hardware.
 *               3. Look-ahead Dataflow (0-Bubble):
 *                  - Combinational bypasses allow computation to start on the exact
 *                    same cycle data pops from the FIFO, eliminating pipeline bubbles.
 *               4. Diagonal Skew Engine:
 *                  - Systolic Arrays require inputs to arrive in a staggered "staircase"
 *                    (diagonal wavefront) so data aligns spatially and temporally.
 *                    Bank 0 is delayed 0 cycles, Bank 1 by 1 cycle, Bank N by N cycles.
 *               5. FC Bypass & Operand Isolation:
 *                  - For FC layers (1x1 operations without sliding), data routes
 *                    directly to Column 0.
 *                  - Unused columns are strictly zeroed out to prevent downstream
 *                    combinational logic from toggling (saving dynamic power).
 *
 * @FilePath: /thesis/hardware/rtl/compute/protocol/stream_if.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l1memory_ifmap_buffer #(
    parameter int SR_CHAIN_WIDTH = BANK_NUM_W
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // -------------------------------------------------------------------------
    // Control and Status Unit (CSU) Interface
    // -------------------------------------------------------------------------
    input  logic                        fc_mode_i,       // High for FC layers (bypasses shift/skew)
    input  logic                        skew_en_i,       // High to enable diagonal staircase delay
    input  logic [KERNEL_WIDTH-1:0]     kernel_w_i,      // Filter width (K_w)
    input  logic [KERNEL_WIDTH-1:0]     kernel_h_i,      // Filter height (K_h)
    input  logic [BANK_NUM_W-1:0]       l1_ifmap_mask_i, // Active column bitmask (1=active, 0=isolated)

    output logic                        conv_row_has_fed_o, // High when 1 full row has been shifted
    output logic                        conv_win_has_fed_o, // High when entire KxK window is processed

    input  logic                        pop_i,           // Request from compute array
    input  logic                        reload_i,        // Sync reset/flush for FIFO pointers
    input  logic                        is_multi_input_channels_i, // High if switching channels

    // -------------------------------------------------------------------------
    // L2 IFMAP SRAM Interface (Producer)
    // -------------------------------------------------------------------------
    input  logic                        l2_ifmap_valid_i,
    input  logic [L1_IFMAP_WIDTH-1:0]   l2_ifmap_we_i,   // Byte write enable mask
    input  logic signed [BYTE_W-1:0]    l2_ifmap_data_i[L1_IFMAP_WIDTH],

    output logic                        l1_ifmap_almost_full_o,
    output logic                        l1_ifmap_empty_o,

    // -------------------------------------------------------------------------
    // Compute Array Interface (Consumer)
    // -------------------------------------------------------------------------
    output logic                        ifmap_valid_o [SR_CHAIN_WIDTH],
    output logic signed [BYTE_W-1:0]    ifmap_data_o [SR_CHAIN_WIDTH]
);

    // -------------------------------------------------------------------------
    // PART 1: FWFT Elastic FIFO & Pointer Management
    // -------------------------------------------------------------------------
    logic signed [BYTE_W-1:0] mems [L1_IFMAP_DEPTH][L1_IFMAP_WIDTH];
    logic signed [BYTE_W-1:0] fwft_data [L1_IFMAP_WIDTH];

    logic [L1_IFMAP_AW:0] wr_ptr;
    logic [L1_IFMAP_AW:0] rd_ptr;
    logic [L1_IFMAP_AW:0] win_start_ptr;
    logic [L1_IFMAP_AW:0] fifo_used;

    assign fifo_used              = wr_ptr - win_start_ptr;
    assign l1_ifmap_almost_full_o = (fifo_used >= (L1_IFMAP_AW+1)'(L1_IFMAP_DEPTH - 1));
    assign l1_ifmap_empty_o       = (wr_ptr == rd_ptr);

    logic push, pop_fifo, load_en, shift_en;
    assign push     = l2_ifmap_valid_i && (fifo_used < (L1_IFMAP_AW+1)'(L1_IFMAP_DEPTH));
    assign pop_fifo = pop_i && (!l1_ifmap_empty_o);

    // FIFO Pointer Control with 2D Window Backtracking
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fifo_pointers
        if (!rst_async_n_i) begin
            wr_ptr        <= '0;
            rd_ptr        <= '0;
            win_start_ptr <= '0;
        end else begin
            // Decouple Reload from Push mutual exclusivity.
            // This allows capturing the first valid data on the same cycle as a Reload.
            if (reload_i) begin
                win_start_ptr <= '0;
                rd_ptr        <= '0;
                if (push) begin
                    for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                        mems[0][i] <= l2_ifmap_we_i[i] ? l2_ifmap_data_i[i] : '0;
                    end
                    wr_ptr <= (L1_IFMAP_AW+1)'(1);
                end else begin
                    wr_ptr <= '0;
                end
            end else begin
                // Standard write operation
                if (push) begin
                    for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                        mems[wr_ptr[L1_IFMAP_AW-1:0]][i] <= l2_ifmap_we_i[i] ? l2_ifmap_data_i[i] : '0;
                    end
                    wr_ptr <= wr_ptr + 1'b1;
                end

                // Read pointer and window anchor management
                if (!fc_mode_i) begin
                    if (conv_win_has_fed_o) begin
                        if (!is_multi_input_channels_i) begin
                            win_start_ptr <= win_start_ptr + 1'b1;
                            rd_ptr        <= win_start_ptr + 1'b1;
                        end else begin
                            if (pop_fifo) rd_ptr <= rd_ptr + 1'b1;
                        end
                    end else if (pop_fifo) begin
                        rd_ptr <= rd_ptr + 1'b1;
                    end
                end else begin
                    // Simple FIFO behavior in FC mode
                    if (pop_fifo) begin
                        rd_ptr        <= rd_ptr + 1'b1;
                        win_start_ptr <= win_start_ptr + 1'b1;
                    end
                end
            end
        end
    end : fifo_pointers

    // Asynchronous FWFT Output (0-bubble pipeline)
    always_comb begin
        for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr[L1_IFMAP_AW-1:0]][i];
        end
    end

    // -------------------------------------------------------------------------
    // PART 2: Shift Register FSM (Row Sliding & Concatenation)
    // -------------------------------------------------------------------------
    typedef enum logic {
        IDLE,
        SHIFT
    } sr_state_t;

    sr_state_t sr_state_q, sr_state_d;

    logic [KERNEL_WIDTH-1:0] cnt_k_w;
    logic [KERNEL_WIDTH-1:0] row_cnt;

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            sr_state_q <= IDLE;
            cnt_k_w    <= '0;
            row_cnt    <= '0;
        end else if (reload_i) begin
            sr_state_q <= IDLE;
            cnt_k_w    <= '0;
            row_cnt    <= '0;
        end else begin
            sr_state_q <= sr_state_d;

            if (!fc_mode_i) begin
                if (sr_state_q == IDLE && load_en && (kernel_w_i > 1)) begin
                    cnt_k_w <= '0;
                end else if (sr_state_q == SHIFT) begin
                    cnt_k_w <= cnt_k_w + 1'b1;
                end

                if (conv_row_has_fed_o) begin
                    if (row_cnt == kernel_h_i - 1'b1) row_cnt <= '0;
                    else                              row_cnt <= row_cnt + 1'b1;
                end
            end
        end
    end

    always_comb begin
        sr_state_d         = sr_state_q;
        conv_row_has_fed_o = 1'b0;
        conv_win_has_fed_o = 1'b0;
        load_en            = 1'b0;
        shift_en           = 1'b0;

        if (!fc_mode_i) begin
            case (sr_state_q)
                IDLE: begin
                    if (pop_i && !l1_ifmap_empty_o) begin
                        load_en = 1'b1;
                        if (kernel_w_i == 1) begin
                            conv_row_has_fed_o = 1'b1;
                            if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1;
                        end else begin
                            sr_state_d = SHIFT;
                        end
                    end
                end
                SHIFT: begin
                    shift_en = 1'b1;
                    if (cnt_k_w == kernel_w_i - 2) begin
                        conv_row_has_fed_o = 1'b1;
                        if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1;
                        sr_state_d = IDLE;
                    end
                end
            endcase
        end
    end

    logic signed [BYTE_W-1:0] sr_chain[L1_IFMAP_WIDTH];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int i = 0; i < L1_IFMAP_WIDTH; i++) sr_chain[i] <= '0;
        end else if (!fc_mode_i) begin
            if (load_en) begin
                for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                    sr_chain[i] <= fwft_data[i];
                end
            end else if (shift_en) begin
                for (int i = 0; i < L1_IFMAP_WIDTH - 1; i++) begin
                    sr_chain[i] <= sr_chain[i+1];
                end
                sr_chain[L1_IFMAP_WIDTH-1] <= '0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // PART 3: Skew Engine & FC Bypass Routing
    // -------------------------------------------------------------------------
    logic signed [BYTE_W-1:0] head_data [BANK_NUM_W];
    logic                     head_valid[BANK_NUM_W];

    always_comb begin
        for (int i = 0; i < BANK_NUM_W; i++) begin
            if (fc_mode_i) begin
                head_data[i]  = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]) ? fwft_data[0] : '0;
                head_valid[i] = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]);
            end else begin
                logic signed [BYTE_W-1:0] current_val;
                if (load_en)       current_val = fwft_data[i];
                else if (shift_en) current_val = sr_chain[i+1];
                else               current_val = '0;

                head_data[i]  = l1_ifmap_mask_i[i] ? current_val : '0;
                head_valid[i] = (load_en || shift_en) && l1_ifmap_mask_i[i];
            end
        end
    end

    // Diagonal Skew Register Generation (Wavefront Alignment)
    generate
        for (genvar j = 0; j < BANK_NUM_W; j++) begin : gen_ifmap_skew_lanes
            if (j == 0) begin : gen_row_0
                assign ifmap_valid_o[0] = fc_mode_i ? (pop_fifo && l1_ifmap_mask_i[0]) : head_valid[0];
                assign ifmap_data_o[0]  = fc_mode_i ? fwft_data[0]                     : head_data[0];
            end else begin : gen_row_delayed
                logic signed [BYTE_W-1:0] skew_data[j-1:0];
                logic                     skew_valid[j-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        skew_data[0]  <= head_data[j];
                        skew_valid[0] <= head_valid[j];
                        for (int k = 1; k < j; k++) begin
                            skew_data[k]  <= skew_data[k-1];
                            skew_valid[k] <= skew_valid[k-1];
                        end
                    end
                end
                assign ifmap_valid_o[j] = fc_mode_i ? 1'b0 : skew_valid[j-1];
                assign ifmap_data_o[j]  = fc_mode_i ? '0   : skew_data[j-1];
            end
        end
    endgenerate

endmodule : l1memory_ifmap_buffer
