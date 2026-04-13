/**
 * @Author: Qiao Zhang
 * @Date: 2026-04-01 14:46:40
 * @LastEditTime: 2026-04-12 16:47:14
 * @LastEditors: Qiao Zhang
 * @Description: This testbench performs a full-stack hardware-accelerated inference verification for
 *    the Seamless NPU Core. It simulates a complete LeNet-5-like pipeline, encompassing
 *    convolutional and fully-connected layers with automated data movement and
 *    systolic array orchestration.
 *
 *    [Verification Flow]:
 *    1. Initialization: Loads golden weights, biases, and input images (MNIST 28x28)
 *       into simulated L2 memory via DMA.
 *    2. CONV1 Phase: Executes 5x5 convolutions with 6 output channels. Utilizes
 *       tiled input mapping and Ping-Pong buffering to overlap DMA transfers with
 *       systolic array computation.
 *    3. CONV2 Phase: Computes 16 output channels. Demonstrates inter-layer data
 *       dependency management by feeding CONV1 results back into the IFMap buffer.
 *    4. Flattening & FC1: Implements hardware-aware tensor flattening (CHW to 1D).
 *       Configures the systolic array for "FC Mode," utilizing Column 0 vertical
 *       draining for high-precision result extraction.
 *    5. FC2 & FC3 Phases: Progressively reduces dimensionality (120 -> 84 -> 10).
 *       FC3 specifically disables ReLU to preserve raw logit values for classification.
 *    6. Result Export: Captures hardware output via the DMA External Interface and
 *       generates synchronized .hex files for bit-accurate comparison with golden models.
 *
 *    [Key Hardware Features Verified]:
 *    - Dual-bank Ping-Pong DMA scheduling and CSU (Control Status Unit) synchronization.
 *    - Systolic array weight-stationary execution patterns.
 *    - IRQ-driven handshaking between the host CPU and the NPU accelerator.
 *    - Vertical draining logic for FC layers to bypass spatial pooling overhead.
 *
 * @FilePath: /thesis/hardware/rtl/core/core_top.sv
 */


`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"
`include "def_compute.sv"

module tb_core_top();

    // ====================================================================
    // Clock and Reset Generation
    // ====================================================================
    logic clk, rst_n;

    initial begin
        clk = 0;
        forever #5 clk = ~clk;
    end

    initial begin
        rst_n = 0;
        #50 rst_n = 1;
    end

    // ====================================================================
    // System Interfaces
    // ====================================================================
    logic                       cpu_we;
    logic [6:0]                 cpu_addr;
    logic [31:0]                cpu_wdata;
    logic [31:0]                cpu_rdata;

    logic                       dma_ifmap_en;
    logic[L2_IFMAP_AW-1:0]      dma_ifmap_addr;
    logic signed[7:0]           dma_ifmap_wdata [23];

    logic                       dma_wgt_en;
    logic [L2_WEIGHT_AW-1:0]    dma_wgt_addr;
    logic signed [7:0]          dma_wgt_wdata [16];

    logic                       dma_bias_en;
    logic [3:0]                 dma_bias_bank;
    logic [3:0]                 dma_bias_addr;
    logic signed[31:0]          dma_bias_wdata;

    logic                       dma_ext_ready;
    logic                       dma_ext_valid;
    logic [31:0]                dma_ext_addr;
    logic signed [7:0]          dma_ext_wdata [16];
    logic                       irq;
    logic                       sys_has_relu;

    assign dma_ext_ready = 1'b1;

    // ====================================================================
    // DUT Instantiation
    // ====================================================================
    core_top u_core (
        .clk_i              (clk),
        .rst_async_n_i      (rst_n),
        .cpu_we_i           (cpu_we),
        .cpu_addr_i         (cpu_addr),
        .cpu_wdata_i        (cpu_wdata),
        .cpu_rdata_o        (cpu_rdata),
        .dma_ifmap_en_i     (dma_ifmap_en),
        .dma_ifmap_addr_i   (dma_ifmap_addr),
        .dma_ifmap_wdata_i  (dma_ifmap_wdata),
        .dma_wgt_en_i       (dma_wgt_en),
        .dma_wgt_addr_i     (dma_wgt_addr),
        .dma_wgt_wdata_i    (dma_wgt_wdata),
        .dma_bias_en_i      (dma_bias_en),
        .dma_bias_bank_i    (dma_bias_bank),
        .dma_bias_addr_i    (dma_bias_addr),
        .dma_bias_wdata_i   (dma_bias_wdata),
        .dma_ext_ready_i    (dma_ext_ready),
        .dma_ext_valid_o    (dma_ext_valid),
        .dma_ext_addr_o     (dma_ext_addr),
        .dma_ext_wdata_o    (dma_ext_wdata),
        .has_relu_i         (sys_has_relu),
        .has_scale_i        (1'b1),
        .irq_o              (irq)
    );

    // ====================================================================
    // Global Control & Status Variables
    // ====================================================================
    int                 pending_start_y;
    int                 pending_start_x;
    int                 active_start_y;
    int                 active_start_x;
    int                 local_pool_row;

    logic               is_conv2_phase;
    logic               is_fc1_phase;
    logic               is_fc2_phase;
    logic               is_fc3_phase;

    // --- CONV Data Arrays ---
    logic [7:0]         img_in[0:28*28-1];
    logic [7:0]         padded_img[0:31][0:31];
    logic [47:0]        conv1_w[0:24];
    logic [31:0]        conv1_b [0:5];
    logic [127:0]       conv2_w [0:149];
    logic [31:0]        conv2_b [0:15];
    logic signed[7:0]   conv1_out [0:13][0:13][0:5];
    logic signed [7:0]  conv2_out [0:4][0:4][0:15];

    // --- FC1 Data Arrays ---
    logic [7:0]         fc1_in_data [0:399];
    logic [127:0]       fc1_w_data [0:3199];
    logic [31:0]        fc1_b_data [0:127];
    // Record exactly 8 groups x 16 rows = 128 valid neurons
    logic signed [7:0]  fc1_out_raw [0:7][0:15];

    // --- FC2 Data Arrays ---
    logic [127:0]       fc2_w_data [0:719];  // 6 groups x 120 length = 720
    logic [31:0]        fc2_b_data[0:95];   // 6 groups x 16 neurons = 96
    // Capture 6 groups x 16 rows = 96 output slots (first 84 are valid)
    logic signed [7:0]  fc2_out_raw [0:5][0:15];

    // --- FC3 Data Arrays ---
    logic [127:0]       fc3_w_data [0:83];   // 1 group x 84 length = 84
    logic[31:0]         fc3_b_data [0:15];   // 1 group x 16 neurons = 16
    // Capture 1 group x 16 rows = 16 output slots (first 10 are valid)
    logic signed [7:0]  fc3_out_raw [0:0][0:15];

    // ====================================================================
    // Initialization Block
    // ====================================================================
    initial begin
        pending_start_y = 0;
        pending_start_x = 0;
        active_start_y  = 0;
        active_start_x  = 0;
        local_pool_row  = 0;

        sys_has_relu    = 1'b1;
        is_conv2_phase  = 1'b0;
        is_fc1_phase    = 1'b0;
        is_fc2_phase    = 1'b0;
        is_fc3_phase    = 1'b0;

        $readmemh("../../hardware/rtl/init_files/conv1/input_image.hex", img_in);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_weights.hex", conv1_w);
        $readmemh("../../hardware/rtl/init_files/conv1/conv1_bias.hex", conv1_b);

        $readmemh("../../hardware/rtl/init_files/conv2/conv2_weights.hex", conv2_w);
        $readmemh("../../hardware/rtl/init_files/conv2/conv2_bias.hex", conv2_b);

        $readmemh("../../hardware/rtl/init_files/fc/fc1_weights.hex", fc1_w_data);
        $readmemh("../../hardware/rtl/init_files/fc/fc1_bias.hex", fc1_b_data);

        $readmemh("../../hardware/rtl/init_files/fc/fc2_weights.hex", fc2_w_data);
        $readmemh("../../hardware/rtl/init_files/fc/fc2_bias.hex", fc2_b_data);

        $readmemh("../../hardware/rtl/init_files/fc/fc3_weights.hex", fc3_w_data);
        $readmemh("../../hardware/rtl/init_files/fc/fc3_bias.hex", fc3_b_data);

        // Pad the input image
        for(int i = 0; i < 32; i++) begin
            for(int j = 0; j < 32; j++) begin
                if(i >= 2 && i < 30 && j >= 2 && j < 30)
                    padded_img[i][j] = img_in[(i-2)*28 + (j-2)];
                else
                    padded_img[i][j] = 8'h00;
            end
        end
    end

    // ====================================================================
    // Utility Tasks
    // ====================================================================
    task static cpu_write(
        input[6:0] addr,
        input [31:0] data
    );
        @(posedge clk);
        cpu_we    <= 1'b1;
        cpu_addr  <= addr;
        cpu_wdata <= data;
        @(posedge clk);
        cpu_we    <= 1'b0;
    endtask

    task static set_dma_target(
        input logic wgt_sel,
        input logic bias_sel
    );
        logic [31:0] cfg_14;

        cfg_14 = 0;
        cfg_14[6] = bias_sel;
        cfg_14[1] = wgt_sel;

        cpu_write(7'h14, cfg_14);
        cpu_write(7'h00, 32'h0000_0100);

        @(posedge clk);
        @(posedge clk);

        wait(u_core.u_csu.update_active == 1'b0);
    endtask

    // ====================================================================
    // CONV Tasks
    // ====================================================================
    task static dma_load_ifmap(
        input int start_in_y,
        input int start_in_x,
        input int num_in_y,
        input int num_in_x,
        input logic ping_pong
    );
        logic [31:0] cfg_14;
        int r, b;

        cfg_14 = 0;
        cfg_14[0] = ping_pong;
        cpu_write(7'h14, cfg_14);

        for (r = 0; r < num_in_y; r++) begin
            @(posedge clk);
            dma_ifmap_en   <= 1'b1;
            dma_ifmap_addr <= r[L2_IFMAP_AW-1:0];

            for (b = 0; b < 23; b++)
                dma_ifmap_wdata[b] <= (b < num_in_x) ? padded_img[start_in_y + r][start_in_x + b] : 8'h00;
        end
        @(posedge clk);
        dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start(
        input int num_out_y,
        input int num_out_x,
        input int num_in_x,
        input logic ping_pong
    );
        logic [31:0] cfg_14;
        logic [22:0] col_mask;

        // Separate assignment, calculate mask at runtime
        col_mask = (1 << num_in_x) - 1;

        cpu_write(7'h10, {col_mask[15:0], 16'h003F});
        cpu_write(7'h50, {16'(num_out_x >> 1), 16'd6});
        cpu_write(7'h08, {16'(num_out_y), 16'd4});

        cfg_14 = 0;
        cfg_14[30:24] = col_mask[22:16];
        cfg_14[6]     = 1'b1;
        cfg_14[1]     = 1'b1;
        cfg_14[0]     = ~ping_pong;

        cpu_write(7'h14, cfg_14);
        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0111);
    endtask

    task static dma_load_conv2_row(
        input int out_y,
        input logic ping_pong
    );
        logic [31:0] cfg_14;
        int l2_addr, ic, r, c;

        l2_addr = 0;
        cfg_14  = 0;
        cfg_14[0] = ping_pong;
        cpu_write(7'h14, cfg_14);

        for (ic = 0; ic < 6; ic++) begin
            for (r = 0; r < 5; r++) begin
                @(posedge clk);
                dma_ifmap_en   <= 1'b1;
                dma_ifmap_addr <= l2_addr[L2_IFMAP_AW-1:0];
                l2_addr++;

                for (c = 0; c < 23; c++)
                    dma_ifmap_wdata[c] <= (c < 14) ? conv1_out[out_y+r][c][ic] : 8'h00;
            end
        end
        @(posedge clk);
        dma_ifmap_en <= 1'b0;
    endtask

    task static config_and_start_conv2(
        input logic ping_pong
    );
        logic [31:0] cfg_14;

        cpu_write(7'h50, {16'd5, 16'd16});
        cpu_write(7'h08, {16'd1, 16'd1});

        cfg_14 = 0;
        cfg_14[6] = 1'b0;
        cfg_14[1] = 1'b0;
        cfg_14[0] = ~ping_pong;

        cpu_write(7'h14, cfg_14);
        cpu_write(7'h20, 0);
        cpu_write(7'h00, 32'h0000_0119);
    endtask

    // ====================================================================
    // FC1 Tasks
    // ====================================================================
    task static set_cfg14(
        input logic w_sel,
        input logic b_sel,
        input logic i_sel
    );
        logic[31:0] cfg_14;

        cfg_14 = 0;
        cfg_14[30:24] = 7'h7F;
        cfg_14[6]     = b_sel;
        cfg_14[1]     = w_sel;
        cfg_14[0]     = i_sel;
        cpu_write(7'h14, cfg_14);
    endtask

    task static dma_load_fc1_ifmap_run();
        int r, b; // Extracted internal variable declarations

        for (r = 0; r < 400; r++) begin
            @(posedge clk);
            dma_ifmap_en       <= 1'b1;
            dma_ifmap_addr     <= r[L2_IFMAP_AW-1:0];
            dma_ifmap_wdata[0] <= fc1_in_data[r]; // Place FC input in Col 0

            for (b = 1; b < 23; b++)
                dma_ifmap_wdata[b] <= 8'h00;
        end
        @(posedge clk);
        dma_ifmap_en <= 1'b0;
    endtask

    task static dma_load_fc1_weight(
        input int group
    );
        int i, b;
        for (i = 0; i < 400; i++) begin
            @(posedge clk);
            dma_wgt_en   <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];

            for (b = 0; b < 16; b++)
                dma_wgt_wdata[b] <= fc1_w_data[group * 400 + i][b*8 +: 8];
        end
        @(posedge clk);
        dma_wgt_en <= 1'b0;
    endtask

    task static dma_load_fc1_bias(
        input int group
    );
        int b;

        for (b = 0; b < 16; b++) begin
            @(posedge clk);
            dma_bias_en    <= 1'b1;
            dma_bias_bank  <= b[3:0];
            dma_bias_addr  <= 0;
            dma_bias_wdata <= fc1_b_data[group * 16 + b];
        end
        @(posedge clk);
        dma_bias_en <= 1'b0;
    endtask

    task static config_and_start_fc();
        cpu_write(7'h08, {16'd1, 16'd1});       // compute_num=1, tile_num=1
        cpu_write(7'h0C, 16'd1);                // ic_num=1
        cpu_write(7'h10, {16'hFFFF, 16'hFFFF}); // Enable 16-row write
        cpu_write(7'h34, 400);                  // fc_len
        cpu_write(7'h3C, 400);                  // win_fetch_len

        // Export only one column (Col 0), outputting 16 rows
        cpu_write(7'h50, {16'd1, 16'd16});      // activate_col=1, activate_row=16
        cpu_write(7'h00, 32'h0000_0103);
    endtask

    // ====================================================================
    // FC2 Tasks
    // ====================================================================

    // Strictly extract the first 120 features from fc1_out_raw to feed into DMA
    task static dma_load_fc2_ifmap_run();
        int count = 0;
        int grp, rr;
        for (grp = 0; grp < 8; grp++) begin
            for (rr = 0; rr < 16; rr++) begin
                if (count < 120) begin
                    @(posedge clk);
                    dma_ifmap_en       <= 1'b1;
                    dma_ifmap_addr     <= count[L2_IFMAP_AW-1:0];
                    dma_ifmap_wdata[0] <= fc1_out_raw[grp][rr]; // FC input occupies Col 0

                    for (int b = 1; b < 23; b++)
                        dma_ifmap_wdata[b] <= 8'h00;

                    count++;
                end
            end
        end
        @(posedge clk);
        dma_ifmap_en <= 1'b0;
    endtask

    task static dma_load_fc2_weight(
        input int group
    );
        int i, b;
        for (i = 0; i < 120; i++) begin
            @(posedge clk);
            dma_wgt_en   <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];

            for (b = 0; b < 16; b++)
                dma_wgt_wdata[b] <= fc2_w_data[group * 120 + i][b*8 +: 8];
        end
        @(posedge clk);
        dma_wgt_en <= 1'b0;
    endtask

    task static dma_load_fc2_bias(
        input int group
    );
        int b;
        for (b = 0; b < 16; b++) begin
            @(posedge clk);
            dma_bias_en    <= 1'b1;
            dma_bias_bank  <= b[3:0];
            dma_bias_addr  <= 0;
            dma_bias_wdata <= fc2_b_data[group * 16 + b];
        end
        @(posedge clk);
        dma_bias_en <= 1'b0;
    endtask

    task static config_and_start_fc2();
        cpu_write(7'h08, {16'd1, 16'd1});       // compute_num=1, tile_num=1
        cpu_write(7'h0C, 16'd1);                // ic_num=1
        cpu_write(7'h10, {16'hFFFF, 16'hFFFF}); // Enable 16-row write
        cpu_write(7'h34, 120);                  // fc_len = 120
        cpu_write(7'h3C, 120);                  // win_fetch_len = 120
        cpu_write(7'h50, {16'd1, 16'd16});      // activate_col=1, activate_row=16
        cpu_write(7'h00, 32'h0000_0103);
    endtask

    // ====================================================================
    // FC3 Tasks
    // ====================================================================
    task static dma_load_fc3_ifmap_run();
        int count = 0;
        int grp, rr;
        for (grp = 0; grp < 6; grp++) begin
            for (rr = 0; rr < 16; rr++) begin
                if (count < 84) begin // Extract 84 outputs from FC2 as FC3 input
                    @(posedge clk);
                    dma_ifmap_en       <= 1'b1;
                    dma_ifmap_addr     <= count[L2_IFMAP_AW-1:0];
                    dma_ifmap_wdata[0] <= fc2_out_raw[grp][rr]; // FC input firmly stays at Col 0

                    for (int b = 1; b < 23; b++)
                        dma_ifmap_wdata[b] <= 8'h00;

                    count++;
                end
            end
        end
        @(posedge clk);
        dma_ifmap_en <= 1'b0;
    endtask

    task static dma_load_fc3_weight(
        input int group
    );
        int i, b;
        for (i = 0; i < 84; i++) begin
            @(posedge clk);
            dma_wgt_en   <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];

            for (b = 0; b < 16; b++)
                dma_wgt_wdata[b] <= fc3_w_data[group * 84 + i][b*8 +: 8];
        end
        @(posedge clk);
        dma_wgt_en <= 1'b0;
    endtask

    task static dma_load_fc3_bias(
        input int group
    );
        int b;
        for (b = 0; b < 16; b++) begin
            @(posedge clk);
            dma_bias_en    <= 1'b1;
            dma_bias_bank  <= b[3:0];
            dma_bias_addr  <= 0;
            dma_bias_wdata <= fc3_b_data[group * 16 + b];
        end
        @(posedge clk);
        dma_bias_en <= 1'b0;
    endtask

    task static config_and_start_fc3();
        cpu_write(7'h08, {16'd1, 16'd1});       // compute_num=1, tile_num=1
        cpu_write(7'h0C, 16'd1);                // ic_num=1
        cpu_write(7'h10, {16'hFFFF, 16'hFFFF});
        cpu_write(7'h34, 84);                   // fc_len = 84
        cpu_write(7'h3C, 84);                   // win_fetch_len = 84
        cpu_write(7'h50, {16'd1, 16'd16});      // activate_col=1, activate_row=16
        cpu_write(7'h00, 32'h0000_0103);
    endtask

    // ====================================================================
    // Main Test Sequence
    // ====================================================================
    initial begin
        // Declared dynamic variables used in for-loops consistently at the top
        //       of the initial block as static local variables.
        int i, r, b, g;
        logic current_pp;
        logic compute_reads_ping;
        logic sel;

        cpu_we       = 0;
        dma_ifmap_en = 0;
        dma_wgt_en   = 0;
        dma_bias_en  = 0;

        wait(rst_n == 1'b1);
        #100;
        watchdog(2ms, "DUT response timeout");

        $display("==================================================");
        $display("[INFO] CONV1 -> CONV2 -> FC1 -> FC2 -> FC3 Simulation Started");
        $display("==================================================");

        // ================= CONV1 Phase =================
        set_dma_target(1'b0, 1'b0);
        for (i = 0; i < 25; i++) begin
            @(posedge clk);
            dma_wgt_en   <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b = 0; b < 16; b++)
                dma_wgt_wdata[b] <= (b < 6) ? conv1_w[i][b*8 +: 8] : 8'h00;
        end
        @(posedge clk);
        dma_wgt_en <= 1'b0;

        for (b = 0; b < 6; b++) begin
            @(posedge clk);
            dma_bias_en    <= 1'b1;
            dma_bias_bank  <= b[3:0];
            dma_bias_addr  <= 0;
            dma_bias_wdata <= conv1_b[b];
        end

        @(posedge clk);
        dma_bias_en <= 1'b0;

        cpu_write(7'h0C, 1);
        cpu_write(7'h30, {8'd6, 8'd16, 8'd5, 8'd5});
        cpu_write(7'h3C, 25);

        dma_load_ifmap(0, 0, 20, 20, 1'b0);
        pending_start_y = 0;
        pending_start_x = 0;
        config_and_start(16, 16, 20, 1'b0);

        dma_load_ifmap(0, 16, 20, 16, 1'b1);
        pending_start_y = 0;
        pending_start_x = 16;
        config_and_start(16, 12, 16, 1'b1);

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        dma_load_ifmap(16, 0, 16, 20, 1'b0);
        pending_start_y = 16;
        pending_start_x = 0;
        config_and_start(12, 16, 20, 1'b0);

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        dma_load_ifmap(16, 16, 16, 16, 1'b1);
        pending_start_y = 16;
        pending_start_x = 16;
        config_and_start(12, 12, 16, 1'b1);

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        $display("[INFO] CONV1 Phase Done.");

        // ================= CONV2 Phase =================
        is_conv2_phase = 1'b1;
        set_dma_target(1'b1, 1'b1);

        for (i = 0; i < 150; i++) begin
            @(posedge clk);
            dma_wgt_en   <= 1'b1;
            dma_wgt_addr <= i[L2_WEIGHT_AW-1:0];
            for (b = 0; b < 16; b++)
                dma_wgt_wdata[b] <= conv2_w[i][b*8 +: 8];
        end
        @(posedge clk);
        dma_wgt_en <= 1'b0;

        for (b = 0; b < 16; b++) begin
            @(posedge clk);
            dma_bias_en    <= 1'b1;
            dma_bias_bank  <= b[3:0];
            dma_bias_addr  <= 0;
            dma_bias_wdata <= conv2_b[b];
        end
        @(posedge clk);
        dma_bias_en <= 1'b0;

        cpu_write(7'h0C, 6);
        cpu_write(7'h30, {8'd16, 8'd10, 8'd5, 8'd5});
        cpu_write(7'h3C, 25);
        cpu_write(7'h10, {14'h3FFF, 16'hFFFF});

        dma_load_conv2_row(0, 1'b0);
        pending_start_y = 0;
        config_and_start_conv2(1'b0);

        for (r = 1; r < 10; r++) begin
            current_pp = (r % 2 == 1);

            wait(irq == 1'b1);
            @(posedge clk);
            cpu_write(7'h04, 32'h0000_0006);
            wait(irq == 1'b0);

            dma_load_conv2_row(r, current_pp);
            pending_start_y = r;
            config_and_start_conv2(current_pp);
        end

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        $display("[INFO] CONV2 Phase Done.");

        // ================= FC1 Phase =================
        is_fc1_phase = 1'b1;
        $display("[INFO] Starting FC1 Phase...");

        // Implement the dynamic Flatten logic (C, H, W layout mapping)
        // Flattens the 3D tensor conv2_out[5][5][16] -> 1D fc1_in_data[400]
        for (int ch = 0; ch < 16; ch++) begin
            for (int rr = 0; rr < 5; rr++) begin
                for (int cc = 0; cc < 5; cc++) begin
                    fc1_in_data[ch * 25 + rr * 5 + cc] = conv2_out[rr][cc][ch];
                end
            end
        end

        // Store IFMap into Ping Bank (load once), and lock reads to Ping Bank eternally (i_sel = 0)
        set_cfg14(1'b1, 1'b1, 1'b1);

        // Hardware synchronization pulse must be inserted here.
        // Forcewrite the previous 1'b1 configuration into the Active Bank to reverse the DMA MUX direction
        cpu_write(7'h00, 32'h0000_0100);
        @(posedge clk);
        @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);
        // ==============================================

        dma_load_fc1_ifmap_run();
        dma_load_fc1_weight(0);
        dma_load_fc1_bias(0);

        // 8 groups, compute 120 outputs (last 8 are invalid padding data)
        for (g = 0; g < 8; g++) begin
            compute_reads_ping = (g % 2 == 0);
            sel = compute_reads_ping ? 1'b0 : 1'b1; // sel=0 -> Compute reads Ping, DMA writes Pong

            // i_sel=0 ensures FC input feature map is always fetched from Ping Bank regardless of Ping-Pong switch
            set_cfg14(sel, sel, 1'b0);

            config_and_start_fc();

            // Load next frame via DMA in background to hide 400 cycle latency
            if (g < 7) begin
                dma_load_fc1_weight(g + 1);
                dma_load_fc1_bias(g + 1);
            end

            wait(irq == 1'b1);
            @(posedge clk);
            cpu_write(7'h04, 32'h0000_0006);
            wait(irq == 1'b0);

            $display("   - FC1 Group %0d computed.", g);
        end

        $display("[INFO] FC1 Phase Done.");

        // ================= FC2 Phase =================
        is_fc1_phase = 1'b0; // Disable FC1 monitor
        is_fc2_phase = 1'b1; // Enable FC2 monitor
        $display("[INFO] Starting FC2 Phase...");

        // Lock IFMap to read Ping Bank (FC2 only has one 120-input frame, no Ping-Pong swap needed)
        set_cfg14(1'b1, 1'b1, 1'b1);
        cpu_write(7'h00, 32'h0000_0100);
        @(posedge clk);
        @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);

        // Rely on DMA to load the IFMap computed from FC1, alongside group 0 weights/bias
        dma_load_fc2_ifmap_run();
        dma_load_fc2_weight(0);
        dma_load_fc2_bias(0);

        // 6 groups, compute 84 outputs (last group has 12 dummy slots)
        for (g = 0; g < 6; g++) begin
            compute_reads_ping = (g % 2 == 0);
            sel = compute_reads_ping ? 1'b0 : 1'b1; // Stagger computation and loading

            set_cfg14(sel, sel, 1'b0);
            config_and_start_fc2();

            // Load next group via DMA in background
            if (g < 5) begin
                dma_load_fc2_weight(g + 1);
                dma_load_fc2_bias(g + 1);
            end

            wait(irq == 1'b1);
            @(posedge clk);
            cpu_write(7'h04, 32'h0000_0006);
            wait(irq == 1'b0);

            $display("   - FC2 Group %0d computed.", g);
        end

        $display("[INFO] FC2 Phase Done.");

        // ================= FC3 Phase =================
        is_fc2_phase = 1'b0;
        is_fc3_phase = 1'b1;

        // [KEY] FC3 is the output layer, disable ReLU to preserve original negative values
        sys_has_relu = 1'b0;

        $display("[INFO] Starting FC3 Phase...");

        // Synchronize bus directions
        set_cfg14(1'b1, 1'b1, 1'b1);
        cpu_write(7'h00, 32'h0000_0100);
        @(posedge clk);
        @(posedge clk);
        wait(u_core.u_csu.update_active == 1'b0);

        dma_load_fc3_ifmap_run();
        dma_load_fc3_weight(0);
        dma_load_fc3_bias(0);

        // FC3 only has 1 compute group, reading from Ping Bank is sufficient
        set_cfg14(1'b0, 1'b0, 1'b0);
        config_and_start_fc3();

        wait(irq == 1'b1);
        @(posedge clk);
        cpu_write(7'h04, 32'h0000_0006);
        wait(irq == 1'b0);

        $display("   - FC3 Group 0 computed.");

        $display("[INFO] FC3 Phase Done. Full Network Inference Completed!");

        export_results();

        // Execute the automated Scoreboard Check!
        check_scoreboard();

        $finish;
    end

    // ====================================================================
    // Intelligent Monitors
    // ====================================================================
    int m_i;
    always @(posedge clk) begin
        if (u_core.u_csu.update_active) begin
            active_start_y <= pending_start_y;
            active_start_x <= pending_start_x;
            local_pool_row <= 0;
        end

        // CONV Monitor
        if (u_core.u_csu.pool_valid_w && !is_fc1_phase) begin
            int oc;
            int act_col;
            int act_row;

            oc      = u_core.u_csu.pool_oc_idx;
            act_col = u_core.u_csu.cfg.activate_col;
            act_row = u_core.u_csu.cfg.activate_row;

            for (m_i = 0; m_i < 8; m_i++) begin
                if (m_i < act_col) begin
                    if (!is_conv2_phase) begin
                        conv1_out[active_start_y / 2 + local_pool_row][active_start_x / 2 + m_i][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end else begin
                        conv2_out[active_start_y / 2][m_i][oc] = u_core.u_csu.pool_out_data_w[m_i];
                    end
                end
            end
            if (!is_conv2_phase && oc == act_row - 1)
                local_pool_row <= local_pool_row + 1;
        end
    end

    // ====================================================================
    // FC Mode Exclusive Listeners: Strictly monitoring Column 0
    // ====================================================================
    int fc_tile_idx;
    int fc_row_idx;

    always @(posedge clk, negedge rst_n) begin
        if(!rst_n) begin
            fc_tile_idx <= '0;
            fc_row_idx  <= '0;
        end else begin
            if (is_fc1_phase && dma_ext_valid) begin
                // Capture data from Column 0
                fc1_out_raw[fc_tile_idx][fc_row_idx] = dma_ext_wdata[0];

                // Intercept early upon reaching 15 to prevent out-of-bounds
                // array access caused by hitting 16
                if (fc_row_idx == 15) begin
                    fc_row_idx  <= 0;
                    fc_tile_idx <= fc_tile_idx + 1;
                end else begin
                    fc_row_idx  <= fc_row_idx + 1;
                end
            end
        end
    end

    int fc2_tile_idx;
    int fc2_row_idx;

    always @(posedge clk, negedge rst_n) begin
        if(!rst_n) begin
            fc2_tile_idx <= '0;
            fc2_row_idx  <= '0;
        end else begin
            if (is_fc2_phase && dma_ext_valid) begin
                fc2_out_raw[fc2_tile_idx][fc2_row_idx] = dma_ext_wdata[0];

                if (fc2_row_idx == 15) begin
                    fc2_row_idx  <= 0;
                    fc2_tile_idx <= fc2_tile_idx + 1;
                end else begin
                    fc2_row_idx  <= fc2_row_idx + 1;
                end
            end
        end
    end

    int fc3_tile_idx;
    int fc3_row_idx;

    always @(posedge clk, negedge rst_n) begin
        if(!rst_n) begin
            fc3_tile_idx <= '0;
            fc3_row_idx  <= '0;
        end else begin
            if (is_fc3_phase && dma_ext_valid) begin
                fc3_out_raw[fc3_tile_idx][fc3_row_idx] = dma_ext_wdata[0];

                if (fc3_row_idx == 15) begin
                    fc3_row_idx  <= 0;
                    fc3_tile_idx <= fc3_tile_idx + 1;
                end else begin
                    fc3_row_idx  <= fc3_row_idx + 1;
                end
            end
        end
    end

    // ====================================================================
    // Export Results Task
    // ====================================================================
    task static export_results();
        int fd1, fd2, fd3, fd4, fd5;
        int r, c, k, grp, rr;

        logic[47:0]  p1;
        logic [127:0] p2;

        // CONV 1
        fd1 = $fopen("tb_conv1_ofmap.hex", "w");
        for (r = 0; r < 14; r++) begin
            for (c = 0; c < 14; c++) begin
                p1 = 0; // [Fix] Explicitly clear 'p1' for each spatial pixel
                for (k = 0; k < 6; k++)
                    p1 |= ({40'd0, conv1_out[r][c][k]} & 48'hFF) << (k*8);
                $fdisplay(fd1, "%012x", p1);
            end
        end
        $fclose(fd1);

        // CONV 2
        fd2 = $fopen("tb_conv2_ofmap.hex", "w");
        for (r = 0; r < 5; r++) begin
            for (c = 0; c < 5; c++) begin
                p2 = 0; //[Fix] Explicitly clear 'p2' for each spatial pixel
                for (k = 0; k < 16; k++)
                    p2 |= ({120'd0, conv2_out[r][c][k]} & 128'hFF) << (k*8);
                $fdisplay(fd2, "%032x", p2);
            end
        end
        $fclose(fd2);

        // FC1 pure output (automatically trimming the last 8 dummy channels)
        fd3 = $fopen("tb_fc1_ofmap.hex", "w");
        for (grp = 0; grp < 8; grp++) begin
            for (rr = 0; rr < 16; rr++) begin
                // Write only the first 120 authentic neuron results
                if ((grp * 16 + rr) < 120) begin
                    // Extract lower 8 bits, outputting as a 2-character hex format
                    $fdisplay(fd3, "%02x", fc1_out_raw[grp][rr] & 8'hFF);
                end
            end
        end
        $fclose(fd3);

        $display("[INFO] Files Exported Successfully!");

        // FC2 Output
        fd4 = $fopen("tb_fc2_ofmap.hex", "w");
        for (grp = 0; grp < 6; grp++) begin
            for (rr = 0; rr < 16; rr++) begin
                if ((grp * 16 + rr) < 84) begin
                    $fdisplay(fd4, "%02x", fc2_out_raw[grp][rr] & 8'hFF);
                end
            end
        end
        $fclose(fd4);

        // FC3 Output
        fd5 = $fopen("tb_fc3_ofmap.hex", "w");
        for (rr = 0; rr < 16; rr++) begin
            if (rr < 10) begin
                $fdisplay(fd5, "%02x", fc3_out_raw[0][rr] & 8'hFF);
            end
        end
        $fclose(fd5);
    endtask

    // ====================================================================
    // SCOREBOARD & VERIFICATION TASKS (NEW)
    // ====================================================================
    task automatic check_scoreboard();
        $display("");
        $display("==================================================");
        $display("🏆 NPU SCOREBOARD : AUTOMATED BIT-LEVEL CHECK");
        $display("==================================================");

        // CONV1: 14x14 = 196 lines
        compare_layer("CONV1", "tb_conv1_ofmap.hex", "../../hardware/rtl/init_files/conv1/conv1_ofmap.hex", 196);
        // CONV2: 5x5 = 25 lines
        compare_layer("CONV2", "tb_conv2_ofmap.hex", "../../hardware/rtl/init_files/conv2/conv2_ofmap.hex", 25);
        // FC1: 120 lines
        compare_layer("FC1",   "tb_fc1_ofmap.hex",   "../../hardware/rtl/init_files/fc/fc1_ofmap.hex", 120);
        // FC2: 84 lines
        compare_layer("FC2",   "tb_fc2_ofmap.hex",   "../../hardware/rtl/init_files/fc/fc2_ofmap.hex", 84);
        // FC3: 10 lines
        compare_layer("FC3",   "tb_fc3_ofmap.hex",   "../../hardware/rtl/init_files/fc/fc3_ofmap.hex", 10);

        $display("==================================================");
    endtask

    task automatic compare_layer(
        input string layer_name,
        input string dut_file,
        input string gld_file,
        input int num_lines
    );
        int fd_dut, fd_gld;
        int i, err_cnt;
        logic [127:0] val_dut, val_gld; // Handles up to 128-bit hex lines natively
        int r_dut, r_gld;

        fd_dut = $fopen(dut_file, "r");
        fd_gld = $fopen(gld_file, "r");

        if (fd_dut == 0 || fd_gld == 0) begin
            $display("[ERROR] %s: Cannot open files! DUT: %0d, GLD: %0d", layer_name, fd_dut, fd_gld);
            if (fd_dut != 0) $fclose(fd_dut);
            if (fd_gld != 0) $fclose(fd_gld);
            return;
        end

        err_cnt = 0;
        for (i = 0; i < num_lines; i++) begin
            r_dut = $fscanf(fd_dut, "%h", val_dut);
            r_gld = $fscanf(fd_gld, "%h", val_gld);

            if (r_dut != 1 || r_gld != 1) begin
                $display("[ERROR] %s: Reached unexpected EOF at line %0d", layer_name, i);
                err_cnt++;
                break;
            end

            if (val_dut !== val_gld) begin
                if (err_cnt < 10) begin
                    $display("[MISMATCH] %s Line %0d: Expected %h, Got %h", layer_name, i, val_gld, val_dut);
                end
                err_cnt++;
            end
        end

        if (err_cnt == 0) begin
            $display("[PASS] %s Verification Passed! (%0d lines strictly matched)", layer_name, num_lines);
        end else begin
            $display("[FAIL] %s Verification Failed with %0d errors.", layer_name, err_cnt);
        end

        $fclose(fd_dut);
        $fclose(fd_gld);
    endtask

    // ====================================================================
    // Watchdog Task
    // ====================================================================
    task automatic watchdog(input time timeout, input string msg = "Watchdog timeout!");
        fork
            begin
                #(timeout);
                $error("%s (timeout: %t)", msg, $time);
                $stop;
            end
        join_none
    endtask

endmodule
