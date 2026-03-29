/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-25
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
 * @FilePath: /thesis/hardware/rtl/memory/l1memory/l1memory_ifmap_buffer.sv
 */

`timescale 1ns/1ps
`include "def_memory.sv"

module l1memory_ifmap_buffer #(
    parameter int SR_CHAIN_WIDTH = BANK_NUM_W // Number of columns feeding into the compute array
)(
    input  logic                        clk_i,
    input  logic                        rst_async_n_i,

    // ====================================================================
    // 1. Control and Status Unit (CSU) Interface
    // ====================================================================
    input  logic                        fc_mode_i,               // High for Fully Connected layers (bypasses shifting/skew)
    input  logic                        skew_en_i,               // High to enable diagonal staircase delay (Systolic Array mode)
    input  logic [KERNEL_WIDTH-1:0]     kernel_w_i,              // Filter width (K_w)
    input  logic [KERNEL_WIDTH-1:0]     kernel_h_i,              // Filter height (K_h)
    input  logic [BANK_NUM_W-1:0]       l1_ifmap_mask_i,         // Bitmask for active columns (1 = active, 0 = isolate)

    output logic                        conv_row_has_fed_o,        // Flags that 1 full row of a filter window has been processed
    output logic                        conv_win_has_fed_o,        // Flags that an entire KxK window has been processed

    input  logic                        pop_i,                   // Pull request from the downstream compute array
    input  logic                        reload_i,                // Synchronous reset/flush for the FIFO pointers
    input  logic                        is_multi_input_channels_i, // High if switching across channels (alters pointer backtracking)

    // ====================================================================
    // 2. L2 IFMAP SRAM Interface (Producer)
    // ====================================================================
    input  logic                        l2_ifmap_valid_i,        // High when incoming data from L2 is valid
    input  logic [L1_IFMAP_WIDTH-1:0]   l2_ifmap_we_i,           // Byte/Word enable mask for L2 data
    input  logic signed [INT_W-1:0]     l2_ifmap_data_i[L1_IFMAP_WIDTH], // Wide parallel data fetched from L2

    output logic                        l1_ifmap_full_o,         // Backpressure signal to L2 (stop sending)
    output logic                        l1_ifmap_empty_o,        // Status signal indicating no data available

    // ====================================================================
    // 3. Compute Array Interface (Consumer)
    // ====================================================================
    output logic                        ifmap_valid_o[SR_CHAIN_WIDTH], // Valid flag for each respective column
    output logic signed [INT_W-1:0]     ifmap_data_o[SR_CHAIN_WIDTH]   // Data heading into the Systolic Array MACs
);

    // ====================================================================
    // PART 1: FWFT Elastic FIFO & Pointer Management
    // ====================================================================
    // Memory array for the FIFO. Sized to hold `L1_IFMAP_DEPTH` rows,
    // where each row is a wide vector of `L1_IFMAP_WIDTH` elements.
    logic signed [INT_W-1:0] mems[L1_IFMAP_DEPTH][L1_IFMAP_WIDTH];

    // Combinational output of the FIFO (First-Word Fall-Through)
    logic signed [INT_W-1:0] fwft_data[L1_IFMAP_WIDTH];

    // Pointers for circular buffer management
    logic [L1_IFMAP_AW:0] wr_ptr;        // Write pointer (L2 side)
    logic [L1_IFMAP_AW:0] rd_ptr;        // Read pointer (Compute side)
    logic [L1_IFMAP_AW:0] win_start_ptr; // "Anchor" pointer. Remembers the start of the current sliding window

    // FIFO utilization logic (uses extra MSB to distinguish Full vs Empty)
    logic [L1_IFMAP_AW:0] fifo_used;
    assign fifo_used = wr_ptr - win_start_ptr;

    assign l1_ifmap_full_o  = (fifo_used >= L1_IFMAP_DEPTH);
    assign l1_ifmap_empty_o = (wr_ptr == rd_ptr);

    // Internal handshake flags
    logic push, pop_fifo, load_en, shift_en;

    assign push     = l2_ifmap_valid_i && !l1_ifmap_full_o; // Accept data if valid and not full
    assign pop_fifo = pop_i && (!l1_ifmap_empty_o);         // Extract data if requested and available

    // ====================================================================
    // FIFO Pointer Control with 2D Window Backtracking Logic
    // ====================================================================
    always_ff @(posedge clk_i or negedge rst_async_n_i) begin : fifo_pointers
        if (!rst_async_n_i) begin
            wr_ptr        <= '0;
            rd_ptr        <= '0;
            win_start_ptr <= '0;
        end else if (reload_i) begin
            // Synchronous flush (used when moving to a completely new tile/layer)
            wr_ptr        <= '0;
            rd_ptr        <= '0;
            win_start_ptr <= '0;
        end else begin : normal_ptr_rw

            // ----------------------------------------------------------------
            // 1. Write Data (Producer)
            // ----------------------------------------------------------------
            if (push) begin : write_data_ptr
                for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
                    if (l2_ifmap_we_i[i]) mems[wr_ptr[L1_IFMAP_AW-1:0]][i] <= l2_ifmap_data_i[i];
                    else                  mems[wr_ptr[L1_IFMAP_AW-1:0]][i] <= '0; // Operand isolation at write
                end
                wr_ptr <= wr_ptr + 1'b1;
            end : write_data_ptr

            // ----------------------------------------------------------------
            // 2. Read & Backtrack Logic (Consumer)
            // ----------------------------------------------------------------
            if (!fc_mode_i) begin : conv_rd_ptr
                // CONVOLUTION MODE
                if (conv_win_has_fed_o) begin
                    // An entire KxK window has been fed into the compute array.
                    if (!is_multi_input_channels_i) begin
                        // Single-channel spatial sliding:
                        // To slide the window down by 1 row, we must BACKTRACK the read
                        // pointer to (start_of_last_window + 1).
                        win_start_ptr <= win_start_ptr + 1'b1;
                        rd_ptr        <= win_start_ptr + 1'b1;
                    end else begin
                        // Multi-channel accumulation (e.g., Input Channel > 1):
                        // We do NOT backtrack spatially because we need to switch to
                        // the next channel's feature map at the current spatial coordinate.
                        // Note: `win_start_ptr` is ignored here and must be cleared by `reload_i` later.
                        if (pop_fifo) rd_ptr <= rd_ptr + 1'b1;
                    end
                end else if (pop_fifo) begin
                    // Normal row progression within the KxK window
                    rd_ptr <= rd_ptr + 1'b1;
                end
            end : conv_rd_ptr

            else begin : fc_rd_ptr
                // FULLY CONNECTED MODE
                // FC layers have no spatial sliding window (K=1x1). It acts as a
                // straightforward 1D FIFO. Both read and anchor pointers move together.
                if (pop_fifo) begin
                    rd_ptr        <= rd_ptr + 1'b1;
                    win_start_ptr <= win_start_ptr + 1'b1;
                end
            end : fc_rd_ptr

        end : normal_ptr_rw
    end : fifo_pointers

    // FWFT Output: Asynchronously expose the memory array output based on current rd_ptr.
    // This removes 1 cycle of latency, allowing 0-bubble pipeline stalls.
    always_comb begin
        for (int i = 0; i < L1_IFMAP_WIDTH; i++) begin
            fwft_data[i] = mems[rd_ptr[L1_IFMAP_AW-1:0]][i];
        end
    end

    // ====================================================================
    // PART 2: Shift Register FSM (Row Sliding & Concatenation)
    // ====================================================================
    // This FSM takes a wide IFMAP row and shifts it cycle-by-cycle to feed
    // the compute array, imitating a horizontal sliding window (Width = K_w).
    typedef enum logic {
        IDLE,  // Wait for request; Load wide row from FIFO when requested
        SHIFT  // Shift the loaded row left by 1 element per cycle
    } sr_state_t;

    sr_state_t sr_state_q, sr_state_d;

    logic[KERNEL_WIDTH-1:0] cnt_k_w; // Tracks horizontal shifts (columns in window)
    logic[KERNEL_WIDTH-1:0] row_cnt; // Tracks vertical shifts (rows in window)

    // FSM State and Counter Updates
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
                // Track Window Width (K_w)
                // If a new row is loaded and K_w > 1, start counting shifts
                if (sr_state_q == IDLE && load_en && (kernel_w_i > 1)) begin
                    cnt_k_w <= '0;
                end else if (sr_state_q == SHIFT) begin
                    cnt_k_w <= cnt_k_w + 1'b1;
                end

                // Track Window Height (K_h)
                // Whenever a full row is finished shifting, increment the row counter
                if (conv_row_has_fed_o) begin
                    if (row_cnt == kernel_h_i - 1'b1) row_cnt <= '0;
                    else                              row_cnt <= row_cnt + 1'b1;
                end
            end
        end
    end

    // FSM Next-State Logic and Flag Generation
    always_comb begin
        sr_state_d         = sr_state_q;
        conv_row_has_fed_o = 1'b0;
        conv_win_has_fed_o = 1'b0;
        load_en            = 1'b0;
        shift_en           = 1'b0;

        if (!fc_mode_i) begin
            case (sr_state_q)
                IDLE: begin
                    // Compute array is ready (`pop_i`) AND data is available
                    if (pop_i && !l1_ifmap_empty_o) begin
                        load_en = 1'b1; // Load fresh wide vector from FIFO into Shift Register

                        if (kernel_w_i == 1) begin
                            // Special Case: 1xN Convolution. No shifting required.
                            conv_row_has_fed_o = 1'b1;
                            if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1;
                        end else begin
                            // Standard Case: Move to SHIFT to start sliding horizontally
                            sr_state_d = SHIFT;
                        end
                    end
                end

                SHIFT: begin
                    shift_en = 1'b1; // Trigger shift register to move data left

                    // Note: cnt_k_w reaches (kernel_w_i - 2) because IDLE cycle provides the 1st element
                    if (cnt_k_w == kernel_w_i - 2) begin
                        conv_row_has_fed_o = 1'b1; // Finished shifting this row
                        if (row_cnt == kernel_h_i - 1'b1) conv_win_has_fed_o = 1'b1; // Finished all rows
                        sr_state_d = IDLE;       // Go back to fetch the next row
                    end
                end
            endcase
        end
    end

    // The actual hardware Shift Register
    logic signed[INT_W-1:0] sr_chain[L1_IFMAP_WIDTH];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            for (int i = 0; i < L1_IFMAP_WIDTH; i++) sr_chain[i] <= '0;
        end else if (!fc_mode_i) begin
            if (load_en) begin
                // Parallel Load: Snatch the full FWFT width directly
                for (int i = 0; i < L1_IFMAP_WIDTH; i++) sr_chain[i] <= fwft_data[i];
            end else if (shift_en) begin
                // Serial Shift: Move everything down by 1 index (sliding window right)
                for (int i = 0; i < L1_IFMAP_WIDTH - 1; i++) sr_chain[i] <= sr_chain[i+1];
                sr_chain[L1_IFMAP_WIDTH-1] <= '0;
            end
        end
    end

    // ====================================================================
    // PART 3: Skew Engine & FC Bypass Routing
    // ====================================================================
    logic signed [INT_W-1:0] head_data [BANK_NUM_W];
    logic                    head_valid[BANK_NUM_W];

    // Data Selection (Muxing) before Skew
    always_comb begin
        for (int i = 0; i < BANK_NUM_W; i++) begin
            if (fc_mode_i) begin
                // FC Mode: Only Bank 0 receives data directly from the FIFO.
                // All other banks are isolated to 0 to save dynamic power.
                head_data[i]  = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]) ? fwft_data[0] : '0;
                head_valid[i] = (i == 0 && pop_fifo && l1_ifmap_mask_i[0]);
            end else begin
                // CONV Mode: Select between raw FWFT data (cycle 0) or Shifted data (cycle 1+)
                logic signed [INT_W-1:0] current_val;
                if (load_en)       current_val = fwft_data[i];
                else if (shift_en) current_val = sr_chain[i+1];
                else               current_val = '0;

                // Apply Operand Isolation mask
                head_data[i]  = l1_ifmap_mask_i[i] ? current_val : '0;
                head_valid[i] = (load_en || shift_en) && l1_ifmap_mask_i[i];
            end
        end
    end

    // --------------------------------------------------------------------
    // Diagonal Skew Register Generation
    // --------------------------------------------------------------------
    // Creates a staggered delay for a 2D Systolic Array:
    // Col 0: No delay
    // Col 1: 1 cycle delay
    // Col 2: 2 cycle delay
    // ...
    // Col N: N cycle delay
    generate
        for (genvar j = 0; j < BANK_NUM_W; j++) begin : gen_ifmap_skew_lanes

            if (j == 0) begin : gen_row_0
                // Column 0 never requires a skew delay
                assign ifmap_valid_o[0] = fc_mode_i ? (pop_fifo && l1_ifmap_mask_i[0]) : head_valid[0];
                assign ifmap_data_o[0]  = fc_mode_i ? fwft_data[0]                     : head_data[0];

            end else begin : gen_row_delayed
                // Columns 1 to N require shifting pipeline registers
                logic signed [INT_W-1:0] skew_data[j-1:0];
                logic                    skew_valid[j-1:0];

                always_ff @(posedge clk_i or negedge rst_async_n_i) begin
                    if (!rst_async_n_i) begin
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (fc_mode_i || reload_i) begin
                        // Flush skew registers during reset/reload or FC Mode (bypassed)
                        for (int k = 0; k < j; k++) begin
                            skew_data[k]  <= '0;
                            skew_valid[k] <= 1'b0;
                        end
                    end else if (skew_en_i) begin
                        // Shift data down the pipeline delay line
                        skew_data[0]  <= head_data[j];
                        skew_valid[0] <= head_valid[j];
                        for (int k = 1; k < j; k++) begin
                            skew_data[k]  <= skew_data[k-1];
                            skew_valid[k] <= skew_valid[k-1];
                        end
                    end
                end

                // In FC mode, Columns > 0 are disabled completely
                assign ifmap_valid_o[j] = fc_mode_i ? 1'b0 : skew_valid[j-1];
                assign ifmap_data_o[j]  = fc_mode_i ? '0   : skew_data[j-1];
            end
        end
    endgenerate

endmodule : l1memory_ifmap_buffer
