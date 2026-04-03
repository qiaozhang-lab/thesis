`timescale 1ns/1ps
`include "def_basic.sv"
`include "def_memory.sv"

module l2memory_ifmap_buffer (
    input  logic                                clk_i,
    input  logic                                rst_async_n_i,

    input  logic                                ifmap_sel_i,
    input  logic [L2_IFMAP_BANK-1:0]            ifmap_col_mask_i, // 仅用于 Read 端的功耗隔离

    input  logic                                agu_ifmap_rd_en_i,
    input  logic [L2_IFMAP_AW-1:0]              agu_ifmap_addr_i,
    output logic                                l2_ifmap_valid_o,
    output logic [L2_IFMAP_BANK-1:0]            l2_ifmap_we_o,
    output logic signed [BYTE_W-1:0]            l2_ifmap_data_o[L2_IFMAP_BANK],

    input  logic                                dma_en_i,
    input  logic [L2_IFMAP_AW-1:0]              dma_addr_i,
    input  logic signed [BYTE_W-1:0]            dma_wdata_i[L2_IFMAP_BANK]
);

    logic signed [BYTE_W-1:0] ram_a [L2_IFMAP_BANK][L2_IFMAP_DEPTH];
    logic signed[BYTE_W-1:0] ram_b [L2_IFMAP_BANK][L2_IFMAP_DEPTH];

    logic [L2_IFMAP_BANK-1:0] ram_a_we,    ram_b_we;
    logic [L2_IFMAP_BANK-1:0] ram_a_re,    ram_b_re;
    logic[L2_IFMAP_AW-1:0]   ram_a_waddr, ram_b_waddr;
    logic[L2_IFMAP_AW-1:0]   ram_a_raddr, ram_b_raddr;
    logic signed [BYTE_W-1:0] ram_a_din[L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_din[L2_IFMAP_BANK];

    always_comb begin
        if (ifmap_sel_i == 1'b0) begin
            // sel=0: Compute 读 A (带 Mask)，DMA 写 B (全开，无 Mask 解耦)
            ram_a_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_a_raddr = agu_ifmap_addr_i;
            ram_a_we    = '0;
            ram_a_waddr = '0;
            ram_a_din   = '{default: '0};

            ram_b_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0; // 全带宽写入
            ram_b_waddr = dma_addr_i;
            ram_b_din   = dma_wdata_i;
            ram_b_re    = '0;
            ram_b_raddr = '0;
        end else begin
            // sel=1: Compute 读 B (带 Mask)，DMA 写 A (全开，无 Mask 解耦)
            ram_b_re    = (agu_ifmap_rd_en_i) ? ifmap_col_mask_i : '0;
            ram_b_raddr = agu_ifmap_addr_i;
            ram_b_we    = '0;
            ram_b_waddr = '0;
            ram_b_din   = '{default: '0};

            ram_a_we    = (dma_en_i) ? {L2_IFMAP_BANK{1'b1}} : '0; // 全带宽写入
            ram_a_waddr = dma_addr_i;
            ram_a_din   = dma_wdata_i;
            ram_a_re    = '0;
            ram_a_raddr = '0;
        end
    end

    generate
        for (genvar b = 0; b < L2_IFMAP_BANK; b++) begin : gen_physical_banks
            always_ff @(posedge clk_i) begin
                if (ram_a_we[b]) ram_a[b][ram_a_waddr] <= ram_a_din[b];
                if (ram_b_we[b]) ram_b[b][ram_b_waddr] <= ram_b_din[b];
            end
        end
    endgenerate

    logic sel_q;
    logic [L2_IFMAP_BANK-1:0] mask_q;
    logic signed [BYTE_W-1:0] ram_a_dout_q[L2_IFMAP_BANK];
    logic signed [BYTE_W-1:0] ram_b_dout_q[L2_IFMAP_BANK];

    always_ff @(posedge clk_i or negedge rst_async_n_i) begin
        if (!rst_async_n_i) begin
            l2_ifmap_valid_o <= 1'b0;
            sel_q            <= 1'b0;
            mask_q           <= '0;
            for(int b=0; b<L2_IFMAP_BANK; b++) begin
                ram_a_dout_q[b] <= '0;
                ram_b_dout_q[b] <= '0;
            end
        end else begin
            l2_ifmap_valid_o <= agu_ifmap_rd_en_i;
            sel_q            <= ifmap_sel_i;
            mask_q           <= ifmap_col_mask_i; // 锁存掩码用于输出隔离

            for(int b=0; b<L2_IFMAP_BANK; b++) begin
                if (ram_a_re[b]) ram_a_dout_q[b] <= ram_a[b][ram_a_raddr];
                if (ram_b_re[b]) ram_b_dout_q[b] <= ram_b[b][ram_b_raddr];
            end
        end
    end

    assign l2_ifmap_we_o   = mask_q;
    // 输出端：如果 mask_q 为 0 的通道，内部读取逻辑不会使能，这里自然保持前值或默认0，达到隔离效果
    assign l2_ifmap_data_o = (sel_q == 1'b0) ? ram_a_dout_q : ram_b_dout_q;

endmodule : l2memory_ifmap_buffer
