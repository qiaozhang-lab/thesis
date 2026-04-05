/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-26 19:03:22
 * @LastEditTime: 2026-04-05 15:49:11
 * @LastEditors: Qiao Zhang
 * @Description: L1 Weight Buffer & Skew Engine.
 *  - - -       ARCHITECTURAL DESIGN:   - - -
 * This module implements a First-Word Fall-Through (FWFT) FIFO combined with
 * a diagonal skew engine to feed weights into the systolic array.
 *
 * - - -        KEY FEATURES:           - - -
 * 1. Zero-Latency Output: Removed the head-stage delay to achieve 0-cycle
 *    base latency, ensuring perfect timing alignment with the IFMap Buffer.
 * 2. FWFT FIFO: Uses combinational read-out to expose data immediately
 *    upon reaching the read pointer.
 * 3. Diagonal Skew Engine: Staggers the weight delivery across the array height.
 *    Row 0 has 0-cycle delay, while Row N has N-cycle delay.
 * 4. FC Mode Support: Provides a bypass path for Fully Connected layers
 *    where spatial skewing is not required.
 * @FilePath: /thesis/hardware/rtl/memory/l2memory/l2memory_bias_buffer.sv
 */

`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l1memory_weight_buffer (
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // Control Signals
    input  logic                        fc_mode_i,        // 1: Fully-Connected, 0: Convolution
    input  logic                        skew_en_i,        // Enable systolic diagonal delay
    input  logic                        reload_i,         // Synchronous pointer reset
    input  logic                        pop_i,            // Downstream read request
    input  logic [L1_WEIGHT_WIDTH-1:0]  l1_weight_mask_i, // Column-wise operand isolation mask

    // L2 Interface (Producer)
    input  logic                        l2_weight_valid_i,
    input  logic [L1_WEIGHT_WIDTH-1:0]  l2_weight_we_i,
    input  logic signed [BYTE_W-1:0]    l2_weight_data_i [L1_WEIGHT_WIDTH],

    output logic                        l1_weight_almost_full_o,
    output logic                        l1_weight_empty_o,

    // Compute Interface (Consumer)
    output logic                        weight_valid_o [L1_WEIGHT_WIDTH],
    output logic signed [BYTE_W-1:0]    weight_data_o  [L1_WEIGHT_WIDTH]
);

    // -------------------------------------------------------------------------
    // PART 1: FWFT FIFO Logic
    // -------------------------------------------------------------------------
    localparam logic [$clog2(L1_WEIGHT_DEPTH):0] FIFO_UPPER_LINE =
        ($clog2(L1_WEIGHT_DEPTH)+1)'(L1_WEIGHT_DEPTH - 2);

    logic signed [BYTE_W-1:0] mems [L1_WEIGHT_DEPTH][L1_WEIGHT_WIDTH];
    logic [L1_WEIGHT_AW-1:0]  wr_ptr;
    logic [L1_WEIGHT_AW-1:0]  rd_ptr;
    logic [L1_WEIGHT_AW:0]    fifo_cnt;

    logic push;
    logic pop;

    assign push = l2_weight_valid_i && (fifo_cnt < (L1_WEIGHT_AW+1)'(L1_WEIGHT_DEPTH));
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
                rd_ptr <= '0;
                // Conflict handling: Allows writing to index 0 during a reload cycle
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[0][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr   <= L1_WEIGHT_AW'(1);
                    fifo_cnt <= (L1_WEIGHT_AW+1)'(1);
                end else begin
                    wr_ptr   <= '0;
                    fifo_cnt <= '0;
                end
            end else begin
                // Standard write operation with wrap-around
                if (push) begin
                    for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
                        mems[wr_ptr][i] <= l2_weight_we_i[i] ? l2_weight_data_i[i] : '0;
                    end
                    wr_ptr <= (wr_ptr == L1_WEIGHT_AW'(L1_WEIGHT_DEPTH - 1)) ? '0 : wr_ptr + 1'b1;
                end

                // Standard read operation with wrap-around
                if (pop) begin
                    rd_ptr <= (rd_ptr == L1_WEIGHT_AW'(L1_WEIGHT_DEPTH - 1)) ? '0 : rd_ptr + 1'b1;
                end

                // Occupancy counter update
                if (push && !pop) begin
                    fifo_cnt <= fifo_cnt + 1'b1;
                end else if (!push && pop) begin
                    fifo_cnt <= fifo_cnt - 1'b1;
                end
            end
        end
    end : fifo_logic

    // FWFT Data Selection: Asynchronous read-out based on current rd_ptr
    logic signed [BYTE_W-1:0] fwft_data [L1_WEIGHT_WIDTH];
    always_comb begin
        for (int i = 0; i < L1_WEIGHT_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr][i];
        end
    end

    // -------------------------------------------------------------------------
    // PART 2: Skew Engine (Wavefront Generator)
    // -------------------------------------------------------------------------
    // Generates the staggered delivery of weights required for systolic operation.
    generate
        for (genvar i = 0; i < L1_WEIGHT_WIDTH; i++) begin : gen_weight_skew_lanes
            // Operand Isolation: Force data to 0 if the mask bit is low to save dynamic power
            wire signed [BYTE_W-1:0] fc_slice = l1_weight_mask_i[i] ? fwft_data[i] : '0;

            // Combinational valid signal based on FWFT status
            wire pop_valid = pop && l1_weight_mask_i[i];

            if (i == 0) begin : gen_row_0
                // Row 0: Direct combinational output (0-cycle delay)
                assign weight_valid_o[0] = fc_mode_i ? pop : pop_valid;
                assign weight_data_o[0]  = fc_slice;

            end else begin : gen_row_delayed
                // Rows 1 to N: Delay lines of length 'i'
                logic signed [BYTE_W-1:0] sr_data  [i-1:0];
                logic                     sr_valid [i-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        // Flush delay lines during reset, reload, or FC mode bypass
                        for (int k = 0; k < i; k++) begin
                            sr_data[k]  <= '0;
                            sr_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        // Shift data through the pipeline registers
                        sr_data[0]  <= fc_slice;
                        sr_valid[0] <= pop_valid;
                        for (int k = 1; k < i; k++) begin
                            sr_data[k]  <= sr_data[k-1];
                            sr_valid[k] <= sr_valid[k-1];
                        end
                    end
                end

                // In FC Mode, the skew engine is bypassed and data is broadcast/passed directly
                assign weight_valid_o[i] = fc_mode_i ? pop      : sr_valid[i-1];
                assign weight_data_o[i]  = fc_mode_i ? fc_slice : sr_data[i-1];
            end
        end
    endgenerate

endmodule : l1memory_weight_buffer
