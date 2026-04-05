# Hardware/Include/Simulation

- - -
# Table of Contents
- [Hardware/Include/Simulation](#hardwareincludesimulation)
- [Table of Contents](#table-of-contents)
- [`def_basic.sv`](#def_basicsv)
  - [Constants in Testbenches](#constants-in-testbenches)
  - [Verification Scenarios](#verification-scenarios)
- [`def_compute.sv`](#def_computesv)
  - [Arithmetic Unit Testing](#arithmetic-unit-testing)
  - [Matrix Flow Simulation](#matrix-flow-simulation)
- [`def_memory.sv`](#def_memorysv)
  - [Memory Modeling](#memory-modeling)
    - [Example Instantiation](#example-instantiation)
  - [Verification Targets](#verification-targets)
- [`def_csu.sv`](#def_csusv)
  - [Testbench Integration](#testbench-integration)
  - [Verification Scenarios](#verification-scenarios-1)


- - -
# `def_basic.sv`

## Constants in Testbenches
The testbench environment uses `def_basic.sv` to drive randomized stimulus:

- **Constraint Randomization:** Kernel sizes in the generator should be constrained by `MAX_KERNEL_W`.
- **Reference Model:** The C++ or Python reference models used for Golden Result generation must be updated if these constants change.

## Verification Scenarios
- **Boundary Test:** Verify the system works with a $1 \times 1$ kernel (minimum) and an $8 \times 8$ kernel (maximum).
- **Data Overflow:** Verify that summing `HALFWORD_W` products into a `WORD_W` accumulator does not cause loss of precision over a full $16 \times 16$ array pass.

- - -
# `def_compute.sv`

## Arithmetic Unit Testing
Modules utilizing the `def_compute` package should undergo rigorous unit testing:

- **Booth Encoder Verification:** Test all 8 possible 3-bit input combinations to ensure they map to the correct `BoothCodeType_t` enum value.
- **Multiplier Edge Cases:** Test multiplication by 0, 1, -1, and -2 (the limits of Radix-4) to ensure the PPG logic handles 2's complement conversion correctly.

## Matrix Flow Simulation
- Verify that the data feeder respects the `MATRIX_W` and `MATRIX_H` boundaries.
- Ensure that the "zero-padding" logic activates correctly when a logical matrix operation does not fill the entire physical systolic array.

- - -
# `def_memory.sv`

## Memory Modeling
During RTL simulation, the parameters in `def_memory.sv` are used to instantiate behavioral models.

### Example Instantiation
```systemverilog
// IFMap L2 Buffer Model
logic [DATA_WIDTH-1:0] ifmap_buffer [L2_IFMAP_BANK][L2_IFMAP_DEPTH];
```

## Verification Targets
*   **Address Bounds**: Verification IP (VIP) must check that `L2_IFMAP_AW` is never exceeded by the DMA controller.
*   **Bank Conflict**: Ensure that the scheduler does not attempt to access multiple words within the same bank in a single cycle.
*   **Overlap Logic**: Validate that the `L1_IFMAP_WIDTH` correctly handles the convolution sliding window overlap for the maximum supported `MAX_KERNEL_W`.

- - -
# `def_csu.sv`

## Testbench Integration
In the verification environment, the CSU configuration can be driven using a simple task:

```systemverilog
task drive_config(csu_cfg_t cfg);
    top.csu_inst.registers <= cfg;
endtask
```
## Verification Scenarios
1.  **Masking Validation**: Set row_mask to 16'h00FF and verify that only the first 8 rows of the systolic array perform valid accumulations.
2.  **Ping-Pong Toggle**: Rapidly switch ifmap_sel between 0 and 1 to ensure no data corruption occurs between tile fetches.
3.  **DMA Stride Test**: Configure wb_ext_lstride with a non-zero value and verify that the external memory model receives data in the expected 2D pattern.
