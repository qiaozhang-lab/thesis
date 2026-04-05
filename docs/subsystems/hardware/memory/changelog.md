# Hardware/Memory/ChangeLog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
---
# Table of Contents
- [Hardware/Memory/ChangeLog](#hardwarememorychangelog)
  - [The format is based on Keep a Changelog.](#the-format-is-based-on-keep-a-changelog)
- [Table of Contents](#table-of-contents)
- [Changelog: `l1memory_ifmap_buffer.sv`](#changelog-l1memory_ifmap_buffersv)
  - [\[1.2.0\] - 2026-04-05](#120---2026-04-05)
    - [Added](#added)
    - [Changed](#changed)
  - [\[1.1.0\] - 2026-03-20](#110---2026-03-20)
    - [Fixed](#fixed)
  - [\[1.0.0\] - 2026-03-08](#100---2026-03-08)
    - [Initial Release](#initial-release)
- [L1 Memory Bias Buffer Changelog](#l1-memory-bias-buffer-changelog)
  - [\[1.0.0\] - 2026-03-24](#100---2026-03-24)
    - [Added](#added-1)
- [Changelog: `l1memory_weight_buffer.sv`](#changelog-l1memory_weight_buffersv)
  - [\[1.2.0\] - 2026-04-05](#120---2026-04-05-1)
    - [Added](#added-2)
    - [Changed](#changed-1)
  - [\[1.1.0\] - 2026-03-26](#110---2026-03-26)
    - [Initial Release](#initial-release-1)
- [Changelog: `l2memory_bias_buffer.sv`](#changelog-l2memory_bias_buffersv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05)
    - [Added](#added-3)
    - [Changed](#changed-2)
  - [\[1.0.0\] - 2026-03-26](#100---2026-03-26)
    - [Initial Release](#initial-release-2)
- [Changelog: `l2memory_ifmap_buffer.sv`](#changelog-l2memory_ifmap_buffersv)
  - [\[1.1.0\] - 2026-03-29](#110---2026-03-29)
    - [Added](#added-4)
    - [Changed](#changed-3)
  - [\[1.0.0\] - 2026-03-15](#100---2026-03-15)
    - [Initial Release](#initial-release-3)
- [Changelog: `l2memory_ofmap_buffer.sv`](#changelog-l2memory_ofmap_buffersv)
  - [\[1.1.0\] - 2026-04-01](#110---2026-04-01)
    - [Added](#added-5)
    - [Changed](#changed-4)
  - [\[1.0.0\] - 2026-03-31](#100---2026-03-31)
    - [Initial Release](#initial-release-4)
- [Changelog: `l2memory_weight_buffer.sv`](#changelog-l2memory_weight_buffersv)
  - [\[1.2.0\] - 2026-04-03](#120---2026-04-03)
    - [Added](#added-6)
    - [Changed](#changed-5)
  - [\[1.1.0\] - 2026-03-31](#110---2026-03-31)
    - [Initial Release](#initial-release-5)
- [Changelog: `memory_top.sv`](#changelog-memory_topsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05-1)
    - [Added](#added-7)
    - [Changed](#changed-6)
  - [\[1.0.0\] - 2026-04-01](#100---2026-04-01)
    - [Initial Release](#initial-release-6)

---
# Changelog: `l1memory_ifmap_buffer.sv`

## [1.2.0] - 2026-04-05
### Added
- Implemented **Operand Isolation** via `l1_ifmap_mask_i` to minimize dynamic power in inactive columns.
- Added support for `is_multi_input_channels_i` to allow backtracking across 3D channel volumes.

### Changed
- Refined `fifo_pointers` logic to allow simultaneous `reload` and `push`.
- Optimized the FWFT (First-Word Fall-Through) path to ensure zero-bubble throughput.

## [1.1.0] - 2026-03-20
### Fixed
- Fixed a bug where `conv_win_has_fed_o` would trigger prematurely on $1 \times 1$ kernels.
- Corrected the diagonal skew depth for the 16th bank.

## [1.0.0] - 2026-03-08
### Initial Release
- Basic elastic FIFO with window backtracking.
- IDLE/SHIFT FSM for sliding window support.
- Static diagonal skew engine.

---
# L1 Memory Bias Buffer Changelog

## [1.0.0] - 2026-03-24
### Added
* Initial release of the `l1memory_bias_buffer` module.
* Implemented FWFT Elastic FIFO using unified 5-bit pointers.
* Added `l2_bias_we_i` for secure per-channel write masking.
* Added `preload_mask_i` for combinational operand isolation (power saving).
* Fully self-checking testbench (`tb_l1memory_bias_buffer.sv`) covering mask edge cases and FIFO boundary conditions.

---
# Changelog: `l1memory_weight_buffer.sv`

## [1.2.0] - 2026-04-05
### Added
- Implemented **Operand Isolation** logic using `l1_weight_mask_i`.
- Added conflict-handling logic for simultaneous `reload_i` and `push`.

### Changed
- Refined FWFT logic to achieve a true 0-cycle base latency for Row 0.
- Updated file metadata and standardized port naming.

## [1.1.0] - 2026-03-26
### Initial Release
- Basic diagonal skew engine implementation.
- Standard wrap-around FIFO pointers.
- FC Mode bypass support.

---
# Changelog: `l2memory_bias_buffer.sv`

## [1.1.0] - 2026-04-05
### Added
- Standardized file header and metadata.
- Implemented `bias_bank_sel_i` controlled clusters for double-buffering.
- Integrated `WORD_W` (32-bit) precision for accumulation compatibility.

### Changed
- Converted AGU read logic to `always_comb` for zero-latency vector delivery.
- Refined DMA write indexing logic to use `L2_BIAS_BANK_AW` for proper bank selection.

## [1.0.0] - 2026-03-26
### Initial Release
- Basic multi-bank bias buffer structure.
- Implementation of independent DMA write and AGU read ports.

---
# Changelog: `l2memory_ifmap_buffer.sv`

## [1.1.0] - 2026-03-29
### Added
- Implemented **Registered Output Stage** to improve timing closure (1-cycle read latency).
- Added `l2_ifmap_we_o` output to propagate the latched mask to L1 buffers.
- Integrated `ifmap_col_mask_i` into the SRAM `read_enable` path for power isolation.

### Changed
- Refined Ping-Pong muxing logic for clearer separation between DMA and Compute paths.
- Updated port widths to use `L2_IFMAP_BANK` parameter from `def_memory.sv`.

## [1.0.0] - 2026-03-15
### Initial Release
- Basic dual-cluster SRAM implementation.
- Simple Ping-Pong switching logic.

---
# Changelog: `l2memory_ofmap_buffer.sv`

## [1.1.0] - 2026-04-01
### Added
- Standardized file header and metadata.
- Implemented `wb_col_mask_i` for column-level power isolation.
- Added a registered output stage to ensure 1GHz+ timing closure.

### Changed
- Refined the Ping-Pong selection logic to use a structural Tile A/Tile B mux.
- Synchronized read logic with `rst_async_n_i` for clean reset behavior of output registers.

## [1.0.0] - 2026-03-31
### Initial Release
- Basic dual-tile OFMap buffer with 16x16 organization.
- Support for concurrent Producer/Consumer access.

---
# Changelog: `l2memory_weight_buffer.sv`

## [1.2.0] - 2026-04-03
### Added
- Implemented **Deterministic X-State handling** for Ping-Pong selection in simulation.
- Integrated **Row-Level Power Isolation** using `row_mask_i`.
- Synchronized mask propagation (`l2_weight_we_o`) for downstream L1 buffers.

### Changed
- Standardized to 1-cycle registered read latency for improved timing closure.
- Updated file headers for thesis documentation compliance.

## [1.1.0] - 2026-03-31
### Initial Release
- Basic Ping-Pong weight buffer architecture.
- Support for vectorized DMA writes.

---
# Changelog: `memory_top.sv`

## [1.1.0] - 2026-04-05
### Added
- Integrated L2 Bias and L1 Bias buffers for serial injection support.
- Added `conv_row_has_fed_o` and `conv_win_has_fed_o` status flags for CSU synchronization.
- Implemented multi-channel support (`csu_is_multi_ic_i`) for 3D convolutions.

### Changed
- Standardized all L2-L1 interfaces with registered read logic for 1GHz timing.
- Refined Ping-Pong control port names for better clarity with AGU integration.

## [1.0.0] - 2026-04-01
### Initial Release
- Top-level integration of IFMap, Weight, and OFMap hierarchies.
- Implementation of the dual-layer (L1/L2) dataflow.

---
**Author:** Qiao Zhang
