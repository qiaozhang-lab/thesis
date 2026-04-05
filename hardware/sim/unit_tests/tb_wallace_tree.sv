/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-07 19:38:01
 * @LastEditTime: 2026-04-05 19:00:56
 * @Description: Automated Self-checking Testbench for wallace tree
 */

`timescale 1ns/1ps
`include "def_compute.sv"

module tb_wallace_tree;

    BoothCodeType_t [3:0] booth_code_i;
    logic [7:0] multiplicand;

    logic [15:0] sum_row_o;
    logic [15:0] carry_row_o;

    wallace_tree dut(
        .booth_code_i(booth_code_i),
        .multiplicand(multiplicand),
        .sum_row_o   (sum_row_o),
        .carry_row_o (carry_row_o)
    );

    //--------------------------------------
    // reference model
    //--------------------------------------
    function automatic signed [15:0] booth_to_int(BoothCodeType_t code);
        case(code)
            Times2    : return  2;
            Times1    : return  1;
            Times0    : return  0;
            TimesNeg1 : return -1;
            TimesNeg2 : return -2;
            default   : return  0;
        endcase
    endfunction

    function automatic signed [15:0] ref_model(
        BoothCodeType_t [3:0] code,
        logic signed [7:0] multiplicand
    );
        logic signed [15:0] result = 0;
        for(int i=0; i<4; i++) begin
            result += booth_to_int(code[i]) * multiplicand <<< (2*i);
        end
        return result;
    endfunction

    //--------------------------------------
    // random test
    //--------------------------------------
    initial begin
        logic signed[15:0] golden;
        logic signed [15:0] dut_result;

        $display("=======================================");
        $display("Start Automated Random Test");
        $display("=======================================");

        repeat(10000) begin

            multiplicand = $urandom;

            if (!std::randomize(booth_code_i)) begin
                $fatal(1, "Randomization failed!");
            end

            #1;

            golden = ref_model(booth_code_i, multiplicand);
            dut_result = sum_row_o + carry_row_o;

            if(dut_result !== golden) begin
                $display("\n================ ERROR ================");
                $display("multiplicand = %0d (8'b%0b)", $signed(multiplicand), multiplicand);
                $display("booth_codes  = {%s, %s, %s, %s}",
                            booth_code_i[3].name(), booth_code_i[2].name(),
                            booth_code_i[1].name(), booth_code_i[0].name());
                $display("golden       = %0d", golden);
                $display("dut          = %0d", dut_result);
                $display("=======================================\n");

                $fatal(1, "Test Failed!");
            end
        end

        $display("\n[SUCCESS] All 10,000 random tests passed flawlessly!\n");
        $finish;
    end

endmodule
