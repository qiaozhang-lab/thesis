/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-02 20:15:32
 * @LastEditTime: 2026-03-10 21:36:31
 * @LastEditors: Qiao Zhang
 * @Description: Get the booth coding result from `booth_encoder.sv`, thus generate partial product and use the Wallace Tree to compress the network
 * @FilePath: /thesis/hardware/rtl/compute/pe/multiplication/wallace_tree.sv
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module wallace_tree(
    input   BoothCodeType_t     [3:0]   booth_code_i    ,
    input   logic [7:0]                 multiplicand_i  ,
    output  logic [15:0]                sum_row_o       ,
    output  logic [15:0]                carry_row_o
);

    logic [15:0]    multiplicand_ext    ; // 16-bits extend multiplicand

    // partial product sum raw value
    logic [15:0]    pp_raw[4]   ; // 8-bits times 8-bits => 16-bits
    logic           corr_bit[4] ; // mark the compensation bit

    // partial product sum which has been shifted
    logic [15:0]    pp_shifted[4]   ;

    // wallace tree compressor mid-result matrix
    logic [15:0]    stage1_matrix[4]    ; // stage 1 mid-result matrix, compress stage1[0:2]=>stage2[0:1] and maintain stage1[3]=>stage2[2]
    logic [15:0]    stage2_matrix[3]    ; // stage 2 mid-result matrix, compress stage2[0:2]=>(sum_row, carry_row)

    assign multiplicand_ext = {{8{multiplicand_i[7]}}, multiplicand_i}  ; // 8-bits multiplicand => 16-bits multiplicand_ext(extend signed bit)
    always_comb begin
        for(int i=0; i<4; i++) begin : gen_partial_product
            unique case (booth_code_i[i])
                Times2      : pp_raw[i] = multiplicand_ext <<< 1    ;
                Times1      : pp_raw[i] = multiplicand_ext          ;
                Times0      : pp_raw[i] = '0                        ;
                TimesNeg1   : pp_raw[i] = ~ multiplicand_ext        ;
                TimesNeg2   : pp_raw[i] = ~ (multiplicand_ext <<< 1);
                default     : pp_raw[i] = multiplicand_ext          ;
            endcase

            // if the booth code is times(-1) or times(-2) , thus mark it as compensation bit
            corr_bit[i] = (booth_code_i[i] == TimesNeg1) || (booth_code_i[i] == TimesNeg2)  ;

            if (i == 3 && corr_bit[3]) begin // avoid to lost an activate bit if pp_raw[6]==1
                pp_raw[i] = pp_raw[i] + 1'b1;
            end
        end : gen_partial_product
    end

    always_comb begin : shift_partial_product_raw_sum
        for(int i=0; i<4; i++) begin
            pp_shifted[i] = pp_raw[i] <<< (2*i);
        end
    end : shift_partial_product_raw_sum


    always_comb begin : handle_stage1
        stage1_matrix[0] = pp_shifted[0];
        stage1_matrix[1] = pp_shifted[1];
        stage1_matrix[2] = pp_shifted[2];
        stage1_matrix[3] = pp_shifted[3];
            // compensation bit: [0], [2], [4], [6]
        stage1_matrix[3][0] = corr_bit[0];
        stage1_matrix[3][2] = corr_bit[1];
        stage1_matrix[3][4] = corr_bit[2];

    end : handle_stage1

    logic [15:0]    stage1_carry_raw    ;
    generate
        for(genvar fa_item=0; fa_item<16; fa_item++) begin : gen_stage1_fa
            full_adder FA(
                .a_i    (stage1_matrix[0][fa_item]),
                .b_i    (stage1_matrix[1][fa_item]),
                .c_i    (stage1_matrix[2][fa_item]),
                .s_o    (stage2_matrix[0][fa_item]),
                .c_o    (stage1_carry_raw[fa_item])
            );
        end : gen_stage1_fa
    endgenerate

    assign stage2_matrix[1] = stage1_carry_raw <<< 1    ;
    assign stage2_matrix[2] = stage1_matrix[3]          ;

    logic [15:0]    stage2_carry_raw    ;

    generate
        for(genvar fa_item=0; fa_item<16; fa_item++) begin : gen_stage2_fa
            full_adder  FA(
                .a_i    (stage2_matrix[0][fa_item]) ,
                .b_i    (stage2_matrix[1][fa_item]) ,
                .c_i    (stage2_matrix[2][fa_item]) ,
                .s_o    (sum_row_o[fa_item])        ,
                .c_o    (stage2_carry_raw[fa_item])
            );
        end : gen_stage2_fa
    endgenerate

    assign carry_row_o = stage2_carry_raw <<< 1 ;
endmodule
