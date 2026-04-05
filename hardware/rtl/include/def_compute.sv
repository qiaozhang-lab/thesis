/**
 * @Author: Qiao Zhang
 * @Date: 2026-03-08 15:34:31
 * @LastEditTime: 2026-04-05 00:41:37
 * @LastEditors: Qiao Zhang
 * @Description: Computational unit definitions and logic types.
 *        Includes matrix dimensions and Booth encoding types for arithmetic logic.
 * @FilePath: /thesis/hardware/rtl/include/def_compute.sv
 */

`ifndef DEF_COMPUTE
`define DEF_COMPUTE

`timescale 1ns/1ps

package def_compute;

    import def_basic::*;

    // -------------------------------------------------------------------------
    // Matrix Computation Dimensions
    // -------------------------------------------------------------------------
    // Defines the operational matrix size, mapped to the systolic array hardware
    parameter int MATRIX_H = SYSTOLIC_ARRAY_H;
    parameter int MATRIX_W = SYSTOLIC_ARRAY_W;

    // -------------------------------------------------------------------------
    // Arithmetic Logic Types
    // -------------------------------------------------------------------------
    /**
     * @brief Radix-4 Booth Encoding Signals
     * Used for partial product generation in high-speed multipliers.
     * Represents the multiplier operand transformations.
     */
    typedef enum logic [2:0] {
        Times2    = 3'b000, // Multiply by 2
        Times1    = 3'b001, // Multiply by 1
        Times0    = 3'b010, // Multiply by 0
        TimesNeg1 = 3'b011, // Multiply by -1
        TimesNeg2 = 3'b100  // Multiply by -2
    } BoothCodeType_t;

endpackage

// Export package to global scope
import def_compute::*;

`endif // DEF_COMPUTE
