/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 22:14:48
 * @LastEditTime: 2026-03-10 21:45:26
 * @LastEditors: Qiao Zhang
 * @Description:
 * @FilePath: /thesis/hardware/sim/unit_tests/tb_pe.sv
 */

/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08
 * @Description: Automated Self-checking Testbench for Integrated Systolic PE
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module tb_conv_pe;

    // Parameters
    parameter int DATA_W = 8;
    parameter int ACC_W  = 32;

    // Clock and Reset
    logic clk_i;
    logic rst_async_n_i;

    // Control Signals
    logic preload_i;
    logic signed[ACC_W-1:0] preload_num_i;
    logic signed [ACC_W-1:0] result_o;

    // Stream Interfaces (Assuming stream_if is defined in def_mac.sv)
    stream_if din_west  ();
    stream_if din_north ();
    stream_if dout_east ();
    stream_if dout_south();

    // =========================================================
    // 1. Instantiate the DUT (Device Under Test)
    // =========================================================
    conv_pe #(
        .DATA_W(DATA_W),
        .ACC_W(ACC_W)
    ) dut (
        .clk_i          (clk_i),
        .rst_async_n_i  (rst_async_n_i),
        .preload_i      (preload_i),
        .preload_num_i  (preload_num_i),

        .din_west       (din_west),
        .dout_east      (dout_east),
        .din_north      (din_north),
        .dout_south     (dout_south),

        .result_o       (result_o)
    );

    // =========================================================
    // 2. Clock Generation
    // =========================================================
    initial begin
        clk_i = 0;
        forever #5 clk_i = ~clk_i; // 10ns period (100MHz)
    end

    // =========================================================
    // 3. Reference Model & Scoreboard (自动检查逻辑)
    // =========================================================
    logic signed [ACC_W-1:0] expected_acc;

    // 队列 Scoreboard：用于追踪流经流水线的数据
    logic signed [DATA_W-1:0] q_east_expected [$];
    logic signed [DATA_W-1:0] q_south_expected [$];

    // 监测输入握手
    wire west_handshake  = din_west.valid  && din_west.ready;
    wire north_handshake = din_north.valid && din_north.ready;

    // 监测输出握手
    wire east_handshake  = dout_east.valid  && dout_east.ready;
    wire south_handshake = dout_south.valid && dout_south.ready;

    // 更新影子累加器和输入队列
    always_ff @(posedge clk_i) begin
        if (!rst_async_n_i) begin
            expected_acc <= '0;
            q_east_expected.delete();
            q_south_expected.delete();
        end else begin
            // MAC Calculation Reference
            if (preload_i) begin
                expected_acc <= preload_num_i;
            end else if (west_handshake && north_handshake) begin
                expected_acc <= expected_acc + (din_west.data * din_north.data);
            end

            // Pipeline tracking
            if (west_handshake)  q_east_expected.push_back(din_west.data);
            if (north_handshake) q_south_expected.push_back(din_north.data);
        end
    end

    // 检查结果和输出队列
    always_ff @(negedge clk_i) begin // 在下降沿检查，避开竞争冒险
        if (rst_async_n_i && !preload_i) begin
            // 检查累加器
            if (result_o !== expected_acc) begin
                $display("\n[MAC ERROR] Expected ACC = %0d, Got = %0d", expected_acc, result_o);
                $fatal(1);
            end

            // 检查向东 (East) 输出的数据
            if (east_handshake) begin
                logic signed[DATA_W-1:0] exp_data;        // 【修复】1. 先声明变量
                exp_data = q_east_expected.pop_front();   // 【修复】2. 每次进入分支时动态赋值

                if (dout_east.data !== exp_data) begin
                    $display("\n[EAST DATA ERROR] Expected = %0d, Got = %0d", exp_data, dout_east.data);
                    $fatal(1);
                end
            end

            // 检查向南 (South) 输出的数据
            if (south_handshake) begin
                logic signed [DATA_W-1:0] exp_data;       // 【修复】1. 先声明变量
                exp_data = q_south_expected.pop_front();  // 【修复】2. 每次进入分支时动态赋值

                if (dout_south.data !== exp_data) begin
                    $display("\n[SOUTH DATA ERROR] Expected = %0d, Got = %0d", exp_data, dout_south.data);
                    $fatal(1);
                end
            end
        end
    end

    // =========================================================
    // 4. Test Sequences & Drivers
    // =========================================================

    // 随机流量生成器 Task
    task automatic run_random_traffic(int num_trans);
        int tx_west_cnt = 0, tx_north_cnt = 0;
        int rx_east_cnt = 0, rx_south_cnt = 0;

        $display("Sending %0d transactions with random stalls & mismatch...", num_trans);

        fork
            // [Thread 1] 发送 West 数据 (带随机停顿)
            begin
                while(tx_west_cnt < num_trans) begin
                    @(negedge clk_i);
                    din_west.valid = ($urandom_range(0, 100) < 70); // 70% 概率有效
                    if (din_west.valid) din_west.data = $urandom;
                    @(posedge clk_i);
                    if (din_west.valid && din_west.ready) tx_west_cnt++;
                end
                @(negedge clk_i) din_west.valid = 0;
            end

            // [Thread 2] 发送 North 数据 (与 West 频率不同，测试 Join 机制)
            begin
                while(tx_north_cnt < num_trans) begin
                    @(negedge clk_i);
                    din_north.valid = ($urandom_range(0, 100) < 40); // 只有 40% 概率有效
                    if (din_north.valid) din_north.data = $urandom;
                    @(posedge clk_i);
                    if (din_north.valid && din_north.ready) tx_north_cnt++;
                end
                @(negedge clk_i) din_north.valid = 0;
            end

            // [Thread 3] 接收 East 数据 (测试下游随机反压 Backpressure)
            begin
                while(rx_east_cnt < num_trans) begin
                    @(negedge clk_i);
                    dout_east.ready = ($urandom_range(0, 100) < 80); // 80% 时间 ready
                    @(posedge clk_i);
                    if (dout_east.valid && dout_east.ready) rx_east_cnt++;
                end
                @(negedge clk_i) dout_east.ready = 1;
            end

            // [Thread 4] 接收 South 数据 (测试下游重度反压)
            begin
                while(rx_south_cnt < num_trans) begin
                    @(negedge clk_i);
                    dout_south.ready = ($urandom_range(0, 100) < 50); // 50% 时间 ready，极度拥堵
                    @(posedge clk_i);
                    if (dout_south.valid && dout_south.ready) rx_south_cnt++;
                end
                @(negedge clk_i) dout_south.ready = 1;
            end
        join

        $display("Traffic completed successfully!");
    endtask


    // =========================================================
    // 5. Main Test Block
    // =========================================================
    initial begin
        $display("=======================================");
        $display("      Systolic PE Simulation Start");
        $display("=======================================");

        // Initialize signals
        rst_async_n_i = 0;
        preload_i     = 0;
        preload_num_i = 0;
        din_west.valid  = 0; din_west.data  = 0;
        din_north.valid = 0; din_north.data = 0;
        dout_east.ready = 1; dout_south.ready = 1;

        // Reset
        #25 rst_async_n_i = 1;
        @(negedge clk_i);

        // --- TEST CASE 1: Preload Test ---
        $display("\n[TEST 1] Running Preload Test...");
        preload_i = 1;
        preload_num_i = 32'd_12345;
        @(negedge clk_i);
        preload_i = 0;
        @(negedge clk_i);
        if (result_o !== 32'd_12345) $fatal("Preload Failed!");
        $display("[TEST 1] Passed.");

        // --- TEST CASE 2: Basic Synchronous Stream Test ---
        $display("\n[TEST 2] Running Basic Synchronous Handshake...");
        // 跑 10 拍完全对齐、无拥堵的数据流
        for(int i=0; i<10; i++) begin
            @(negedge clk_i);
            din_west.valid  = 1; din_west.data  = i;
            din_north.valid = 1; din_north.data = 2; // Every MAC adds i*2
            @(posedge clk_i);
        end
        @(negedge clk_i);
        din_west.valid = 0; din_north.valid = 0;
        // 等待数据流尽
        repeat(5) @(posedge clk_i);
        $display("[TEST 2] Passed.");

        // --- TEST CASE 3: Stress Test (Asynchronous + Backpressure) ---
        $display("\n[TEST 3] Running Random Stress Test...");
        // 此项测试会触发错位输入、下游阻塞，如果你的 PE 有 Bug，这一关绝对过不去。
        run_random_traffic(5000);

        // 检查队列是否排空（有无死锁滞留）
        if (q_east_expected.size() != 0 || q_south_expected.size() != 0) begin
            $fatal(1, "\n[ERROR] Packets lost or stalled in pipeline!");
        end
        $display("[TEST 3] Passed.");


        $display("\n=======================================");
        $display("    ALL TESTS PASSED FLAWLESSLY! 🎉");
        $display("    Accumulator Final Value = %0d", result_o);
        $display("=======================================\n");
        $finish;
    end

endmodule : tb_conv_pe
