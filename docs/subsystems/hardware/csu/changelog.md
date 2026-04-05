# Hardware/CSU/ChangeLog

- - -
# Table of Contents
- [Hardware/CSU/ChangeLog](#hardwarecsuchangelog)
- [Table of Contents](#table-of-contents)
- [Changelog: `csu_agu_bias.sv`](#changelog-csu_agu_biassv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05)
    - [Added](#added)
    - [Changed](#changed)
  - [\[1.0.0\] - 2026-03-26](#100---2026-03-26)
    - [Initial Release](#initial-release)
- [Changelog: `csu_agu_ifmap.sv`](#changelog-csu_agu_ifmapsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05-1)
    - [Added](#added-1)
    - [Changed](#changed-1)
  - [\[1.0.0\] - 2026-03-26](#100---2026-03-26-1)
    - [Initial Release](#initial-release-1)
- [Changelog: `csu_agu_weight.sv`](#changelog-csu_agu_weightsv)
  - [\[1.1.0\] - 2026-03-31](#110---2026-03-31)
    - [Added](#added-2)
    - [Changed](#changed-2)
  - [\[1.0.0\] - 2026-03-26](#100---2026-03-26-2)
    - [Initial Release](#initial-release-2)
- [Changelog: `csu_wb_agu_to_buf.sv`](#changelog-csu_wb_agu_to_bufsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05-2)
    - [Added](#added-3)
    - [Changed](#changed-3)
  - [\[1.0.0\] - 2026-04-01](#100---2026-04-01)
    - [Initial Release](#initial-release-3)
- [Changelog: `csu_pooling_unit.sv`](#changelog-csu_pooling_unitsv)
  - [\[1.0.0\] - 2026-04-01](#100---2026-04-01-1)
    - [Added](#added-4)
- [Changelog: `csu_wb_agu_to_ext.sv`](#changelog-csu_wb_agu_to_extsv)
  - [\[1.0.0\] - 2026-04-01](#100---2026-04-01-2)
    - [Added](#added-5)
- [Changelog: `csu_regfile.sv`](#changelog-csu_regfilesv)
  - [\[1.2.0\] - 2026-04-02](#120---2026-04-02)
    - [Added](#added-6)
    - [Changed](#changed-4)
  - [\[1.1.0\] - 2026-03-26](#110---2026-03-26)
    - [Initial Release](#initial-release-4)
- [Changelog: `csu_main_fsm.sv`](#changelog-csu_main_fsmsv)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05-3)
    - [Added](#added-7)
    - [Changed](#changed-5)
  - [\[1.0.0\] - 2026-03-20](#100---2026-03-20)
    - [Initial Release](#initial-release-5)
- [Changelog: `csu_top.sv`](#changelog-csu_topsv)
  - [\[1.2.0\] - 2026-04-05](#120---2026-04-05)
    - [Added](#added-8)
    - [Changed](#changed-6)
  - [\[1.1.0\] - 2026-04-01](#110---2026-04-01)
    - [Added](#added-9)


- - -
# Changelog: `csu_agu_bias.sv`

## [1.1.0] - 2026-04-05
### Added
- Standardized file header and metadata.
- Integrated backpressure check for `l1_bias_full_i`.

### Changed
- Refined FSM transition logic for more robust "Done" pulse generation.
- Updated address port to match `L2_BIAS_AW` parameter.

## [1.0.0] - 2026-03-26
### Initial Release
- Basic IDLE/FETCH FSM implementation for atomic bias fetching.

---
# Changelog: `csu_agu_ifmap.sv`

## [1.1.0] - 2026-04-05
### Added
- Implemented **Input Channel (IC) Barrier** (`ST_WAIT_SWITCH`) for 3D convolution support.
- Added `agu_switch_ready_o` and `ctrl_switch_pulse_i` for FSM synchronization.
- Integrated `ic_fetch_done_o` pulse for channel-level monitoring.

### Changed
- Refined the `calc_fetch_params` block to handle 3D Conv vs 2D Conv backtracking logic more cleanly.
- Updated address width to `L2_IFMAP_AW` for consistency with memory definitions.

## [1.0.0] - 2026-03-26
### Initial Release
- Basic addressing for FC and 2D Convolution.
- Backpressure support for L1 buffers.

---
# Changelog: `csu_agu_weight.sv`

## [1.1.0] - 2026-03-31
### Added
- Implemented **Barrier Synchronization** logic (`WAIT_SWITCH` state).
- Added `agu_switch_ready_o` for better observability by the Top FSM.
- Integrated `is_multi_ic_i` parameter to support 3D convolution volumes.

### Changed
- Standardized port names to match the IFMap AGU for consistency.
- Updated file header and architectural description.

## [1.0.0] - 2026-03-26
### Initial Release
- Basic incremental address generation for weight fetching.
- Integration with L1 Weight Buffer backpressure.

# Changelog: `csu_wb_agu_to_buf.sv`

## [1.1.0] - 2026-04-05
### Added
- Standardized file header with architectural metadata.
- Integrated `tile_h_i` latching (reserved for future partial-drain optimization).

### Changed
- Refined the `agu_buf_done_o` logic to ensure a 16-row fixed barrier for systolic alignment.
- Optimized reset values for address pointers.

## [1.0.0] - 2026-04-01
### Initial Release
- Basic decremental addressing for systolic normalization.
- Handshake logic for Deskew FIFO integration.

---
# Changelog: `csu_pooling_unit.sv`

## [1.0.0] - 2026-04-01
### Added
- Initial implementation of the 2x2 Spatial Pooling Unit.
- Support for Max and Average pooling types.
- Integrated line buffer for vertical reduction.
- Dynamic boundary masking for rows and columns.

---
# Changelog: `csu_wb_agu_to_ext.sv`

## [1.0.0] - 2026-04-01
### Added
- Initial implementation of the Level-3 Write-Back AGU.
- Support for persistent global row counting and line strides.
- Integrated pipeline logic for 1-cycle SRAM read latency.
- Handshake support for external system DMA.

---
# Changelog: `csu_regfile.sv`

## [1.2.0] - 2026-04-02
### Added
- Expanded address decoding to `7'h54` for Lstride support.
- Added `activate_row/col` mapping to address `7'h50`.
- Integrated `bias_sel` and extended `col_mask` mapping in `0x14`.

### Changed
- Refined **Counter Aliasing** logic for `0x08` and `0x0C` to include real-time IC progress.
- Standardized Write-1-to-Clear (W1C) logic for IRQ bits.

## [1.1.0] - 2026-03-26
### Initial Release
- Shadow-Bank (Pending/Active) architecture implementation.
- Basic GCTRL and Base Address register mapping.
- Atomic latch mechanism using `update_active_o`.

---
# Changelog: `csu_main_fsm.sv`

## [1.1.0] - 2026-04-05
### Added
- Implemented **Input Channel (IC) Switch Barrier** logic (`ST_SWITCH`).
- Added `conv_win_has_fed_latch` to handle systolic tail latency.
- Integrated `agu_switch_ready_i` and `ctrl_switch_pulse_o` for AGU synchronization.

### Changed
- Refined `ST_WB` logic to handle tile-to-tile transitions vs. layer completion.
- Optimized `next_ifmap_pop` handshake for 0-bubble sliding window support.
- Updated state definitions to include 3D convolution support.

## [1.0.0] - 2026-03-20
### Initial Release
- Basic systolic FSM with IDLE, PRELOAD, COMPUTE, and DRAIN.
- Support for FC and 2D CONV modes.

---
# Changelog: `csu_top.sv`

## [1.2.0] - 2026-04-05
### Added
- Integrated **Level-3 Egress Pipeline** (Normalization -> Pooling -> DMA).
- Added **Thermometer Code** generation for L1 column masking.
- Implemented `ext_busy_q` to track long-latency DMA transfers.

### Changed
- Standardized `csu_top` to utilize the `csu_cfg_t` struct for internal routing.
- Refined the `agu_auto_loop` logic to support back-to-back row fetches.

## [1.1.0] - 2026-04-01
### Added
- Initial top-level integration of AGUs and Regfile.
- Support for basic FC and CONV dataflows.

---
**Author:** Qiao Zhang
