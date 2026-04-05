# Hardware/Include/Interface

- - -
# Table of Contents
- [Hardware/Include/Interface](#hardwareincludeinterface)
- [Table of Contents](#table-of-contents)
- [Global Constants Interface](#global-constants-interface)
  - [Signal Width Conventions](#signal-width-conventions)
  - [Scalability Porting](#scalability-porting)
- [Computational Interface](#computational-interface)
  - [Booth Multiplier Interface](#booth-multiplier-interface)
  - [Matrix Boundary Logic](#matrix-boundary-logic)
- [Memory Interface Definition](#memory-interface-definition)
  - [Addressing Scheme](#addressing-scheme)
  - [Data Alignment](#data-alignment)
- [CSU Interface Definitions](#csu-interface-definitions)
  - [Consumer Modules](#consumer-modules)
  - [Data Alignment](#data-alignment-1)

- - -
# Global Constants Interface

While `def_basic.sv` does not define a physical bus interface, it defines the signal widths used across all internal interfaces.

## Signal Width Conventions
RTL modules must utilize these parameters for port declarations:

- **Weight/IFMap Ports:** Should use `[HALFWORD_W-1:0]` for standard 16-bit precision.
- **Accumulator Ports:** Should use `[WORD_W-1:0]` to prevent overflow during the summation of 256 PE products.
- **Kernel Configuration:** Control registers receiving kernel sizes from the host should be sized to `[KERNEL_WIDTH-1:0]`.

## Scalability Porting
To scale the array (e.g., to 32x32), only the `SYSTOLIC_ARRAY_W/H` parameters need adjustment; the rest of the RTL will adapt via the imported package values.

- - -
# Computational Interface

The definitions in `def_compute` are primarily used to define the internal signals within the Processing Elements (PEs) and the Multiplier-Accumulator (MAC) units.

## Booth Multiplier Interface
The `BoothCodeType_t` enum is intended to be used as the output of a Booth Encoder and the input to a Partial Product Generator.

```systemverilog
// Recommended signal usage
BoothCodeType_t booth_ctrl;
logic [WORD_W-1:0] partial_product;

always_comb begin
    case (booth_ctrl)
        Times2:    partial_product = multiplicand << 1;
        TimesNeg1: partial_product = ~(multiplicand) + 1'b1;
        // ... rest of logic
    endcase
end
```
## Matrix Boundary Logic
Controllers use `MATRIX_H` and `MATRIX_W` to generate loop boundary signals, ensuring that the systolic flow terminates correctly when a matrix tile has been fully processed.
- - -
# Memory Interface Definition

The `def_memory` package provides the structural constants required to implement standard SRAM interfaces.

## Addressing Scheme
L2 memory addresses are split into a two-level hierarchy to support banking:
1. **Bank Selection:** Used by the crossbar or decoder to route the request to the specific SRAM instance.
    - Width: `L2_XXXX_BANK_AW`
2. **Word Selection:** The internal address used by the SRAM instance.
    - Width: `L2_XXXX_AW`

## Data Alignment
- **Horizontal Vectoring:** IFMap and Bias data are accessed across `BANK_NUM_W`.
- **Vertical Vectoring:** Weight data is banked according to `BANK_NUM_H` to facilitate parallel loading into the systolic array's vertical input ports.

- - -
# CSU Interface Definitions

The `csu_cfg_t` structure is a **packed** SystemVerilog struct, making it ideal for port-based communication between the Control Unit and other sub-modules.

## Consumer Modules
- **Loop Controller:** Uses `compute_num` and `tile_num` to drive FSM transitions.
- **Address Generators (AGU):** Use `ifmap_base` and `wgt_base` combined with stride parameters to calculate SRAM addresses.
- **DMA Controller:** Specifically monitors the `wb_ext` fields to initiate AXI Burst transactions.
- **Systolic Array:** Monitors `row_mask` and `col_mask` to gate clock or data signals for inactive PEs.

## Data Alignment
The structure is defined such that it can be easily mapped to a 32-bit or 64-bit bus. Software drivers should treat the struct as a contiguous memory block starting from the base address of the CSU.
