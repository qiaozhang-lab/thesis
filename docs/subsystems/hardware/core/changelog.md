# Hardware/Core/ChangeLog

- - -
# Table of Contents
- [Hardware/Core/ChangeLog](#hardwarecorechangelog)
- [Table of Contents](#table-of-contents)
- [Changelog: `core_top.sv`](#changelog-core_topsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05)
    - [Added](#added)
    - [Changed](#changed)
  - [\[1.0.0\] - 2026-04-01](#100---2026-04-01)
    - [Initial Release](#initial-release)

- - -
# Changelog: `core_top.sv`

## [1.1.0] - 2026-04-05
### Added
- Integrated **Bias Draining Path** for serial injection into the array.
- Implemented **Pooling-Aware Write-Back** to external DRAM.
- Added support for **3D Convolution (Multi-IC)** barriers in the CSU.

### Changed
- Refined the connection between `csu_top` and `memory_top` to utilize thermometer-coded column masks.
- Optimized the CPU register interface address decoding for larger CSR sets.

## [1.0.0] - 2026-04-01
### Initial Release
- Top-level integration of the 16x16 systolic array.
- Basic Ping-Pong L2 memory support.
- Fully functional CSR register file for host control.

---
**Author:** Qiao Zhang
