# Hardware/Include/Development

- - -
# Table of Contents
- [Hardware/Include/Development](#hardwareincludedevelopment)
- [Table of Contents](#table-of-contents)
- [`def_basic.sv`](#def_basicsv)
  - [Modification Impact](#modification-impact)
  - [Package Maintenance](#package-maintenance)
- [`def_compute.sv`](#def_computesv)
  - [Arithmetic Modifications](#arithmetic-modifications)
  - [Best Practices](#best-practices)
- [`def_memory.sv`](#def_memorysv)
  - [Modification Protocol](#modification-protocol)
  - [Coding Standard](#coding-standard)
- [`def_csu.sv`](#def_csusv)
  - [Adding New Registers](#adding-new-registers)
  - [Constraints](#constraints)

- - -
#  `def_basic.sv`

## Modification Impact
Changing values in `def_basic.sv` has a global impact. Follow these precautions:

1. **Array Scaling:**
   Increasing `SYSTOLIC_ARRAY_W` beyond 32 may lead to timing violations in the broadcast tree logic. Always perform a trial synthesis after changing array dimensions.

2. **Kernel Width:**
   If `KERNEL_WIDTH` is increased to 4 (supporting $16 \times 16$ kernels), ensure the L1 IFMap buffer depth in `def_memory.sv` is also verified, as it depends on `MAX_KERNEL_H`.

3. **Bit-Widths:**
   Avoid using hard-coded integers (e.g., `logic [15:0]`) in RTL. Always use `[HALFWORD_W-1:0]`.

## Package Maintenance
- Always update the `@LastEditTime` in the file header when making changes.
- Ensure the package remains self-contained (do not include other packages inside `def_basic`).


- - -
# `def_compute.sv`

## Arithmetic Modifications
1. **Booth Encoding Updates:**
   - If switching to Radix-8 or higher, the `BoothCodeType_t` enum must be expanded, and the encoding width adjusted.
   - Note that changing the encoding logic directly affects the critical path of the multiplier.

2. **Matrix Scaling:**
   - Logical matrix sizes (`MATRIX_H/W`) are currently hard-coded to physical array sizes. If implementing virtual tiling (where the logical matrix is larger than the physical hardware), these parameters should be decoupled from `def_basic.sv`.

## Best Practices
- **Type Safety:** Always use the `BoothCodeType_t` type for signals passing between encoding and generation logic. Avoid using raw `logic [2:0]` to prevent illegal state assignments.
- **Documentation:** If new arithmetic types (e.g., Fixed-point vs Floating-point types) are added, update the `specification.md` accordingly.


- - -
#  `def_memory.sv`

## Modification Protocol
When scaling the accelerator for different workloads (e.g., larger ResNet models or smaller Edge-cases), follow these rules:

1. **Power of Two Optimization:**
   - Ensure `L2_IFMAP_DEPTH` and `L2_WEIGHT_DEPTH` remain powers of two (e.g., 512, 1024, 2048) to optimize synthesis for FPGA BRAM or ASIC SRAM compilers.

2. **Timing Constraints:**
   - Note that increasing `BANK_NUM_W` increases the fan-out of the address bus. If timing fails, consider adding pipeline stages in the memory decoder.

3. **Automatic Bit-Widths:**
   - Never hard-code address widths in RTL. Always use the provided `_AW` parameters (e.g., `L2_IFMAP_AW`) to ensure the RTL remains correct after scaling.

## Coding Standard
- Use `parameter int` for all definitions to ensure compatibility across Verilator, Vivado, and DC compilers.
- Prefix all memory parameters with the hierarchy level (`L1_` or `L2_`).

- - -
# `def_csu.sv`

## Adding New Registers
When extending the `csu_cfg_t` struct:
1. **Preserve Packing:** Always maintain the `packed` keyword to ensure synthesis tools treat the struct as a single bit-vector.
2. **Alignment:** Try to keep 16-bit and 32-bit fields aligned to their respective boundaries to simplify software header generation (C/C++).
3. **Bit-Ordering:** SystemVerilog packed structs are MSB-to-LSB. The first defined element (`gctrl`) occupies the highest-order bits of the total vector.

## Constraints
- The `col_mask` is currently 23 bits. Ensure this matches the L2 bank count defined in `def_memory.sv`.
- Any change to the struct size must be reflected in the top-level address decoder constants.
