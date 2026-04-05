# Hardware/Include/ChangeLog

- - -
# Table of Contents
- [Hardware/Include/ChangeLog](#hardwareincludechangelog)
- [Table of Contents](#table-of-contents)
- [Changelog: `def_basic.sv`](#changelog-def_basicsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05)
    - [Added](#added)
    - [Changed](#changed)
  - [\[1.0.0\] - 2026-03-27](#100---2026-03-27)
    - [Initial Release](#initial-release)
- [Changelog: `def_compute.sv`](#changelog-def_computesv)
  - [\[1.1.0\] - 2026-04-04](#110---2026-04-04)
    - [Added](#added-1)
    - [Changed](#changed-1)
  - [\[1.0.0\] - 2026-03-08](#100---2026-03-08)
    - [Initial Release](#initial-release-1)
- [Changelog: `def_memory.sv`](#changelog-def_memorysv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05-1)
    - [Added](#added-2)
    - [Changed](#changed-2)
  - [\[1.0.0\] - 2026-03-15](#100---2026-03-15)
    - [Initial Release](#initial-release-2)
- [Changelog: `def_csu.sv`](#changelog-def_csusv)
  - [\[1.2.0\] - 2026-04-02](#120---2026-04-02)
    - [Added](#added-3)
    - [Changed](#changed-3)
  - [\[1.1.0\] - 2026-03-27](#110---2026-03-27)
    - [Initial Release](#initial-release-3)

- - -
# Changelog: `def_basic.sv`

## [1.1.0] - 2026-04-05
### Added
- Standardized file header with metadata.
- Comments for architectural intent of `SYSTOLIC_ARRAY_W/H`.

### Changed
- Increased `SYSTOLIC_ARRAY_W/H` to 16 to meet performance targets for the updated thesis specifications.
- Refined `MAX_KERNEL` calculations using bit-shift logic for clarity.

## [1.0.0] - 2026-03-27
### Initial Release
- Basic definitions for `WORD_W`, `HALFWORD_W`, and `BYTE_W`.
- Initial array configuration at $8 \times 8$.
- Kernel register width set to 3-bit.

- - -
# Changelog: `def_compute.sv`

## [1.1.0] - 2026-04-04
### Added
- Created `BoothCodeType_t` enumeration for Radix-4 Booth Encoding logic.
- Included logic types for high-speed multiplier partial product generation.

### Changed
- Standardized `MATRIX_H` and `MATRIX_W` to pull directly from `def_basic.sv` to ensure architectural consistency.
- Updated file header for better compliance with project documentation standards.

## [1.0.0] - 2026-03-08
### Initial Release
- Basic matrix dimension definitions.
- Initial package structure.

- - -
# Changelog: `def_memory.sv`

All notable changes to the memory hierarchy definitions will be documented in this file.

## [1.1.0] - 2026-04-05
### Added
- Added `L2_IFMAP_BANK_AW` and related bank address width parameters for more modular decoder design.
- Detailed descriptions for L1 and L2 banking logic.

### Changed
- Refined `L1_IFMAP_WIDTH` calculation to specifically include `MAX_KERNEL_W - 1` for proper convolution overlap handling.
- Optimized `L2_OFMAP_DEPTH` and `L2_BIAS_DEPTH` to 16 entries to minimize area for stream-through operations.

## [1.0.0] - 2026-03-15
### Initial Release
- Defined base L1 and L2 configurations.
- Established $clog2 based address width generation.
- Parameterized memory banks relative to `SYSTOLIC_ARRAY` dimensions.

- - -
# Changelog: `def_csu.sv`

## [1.2.0] - 2026-04-02
### Added
- Added `activate_row` and `activate_col` to the write-back parameters for precise DMA control.
- Included `bias_sel` for independent bias buffer management.

### Changed
- Updated `col_mask` to 23 bits to support expanded L2 IFMap banking.
- Reorganized `gctrl` bits to include Pooling types and Write-Back enables.

## [1.1.0] - 2026-03-27
### Initial Release
- Defined `csu_cfg_t` packed struct.
- Established basic register groups for Global Control, Task Hierarchy, and L2 Addressing.
---
**Author:** Qiao Zhang
