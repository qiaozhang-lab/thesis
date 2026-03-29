# Hardware/Memory/ChangeLog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).
---
# Table of Contents
- [Hardware/Memory/ChangeLog](#hardwarememorychangelog)
  - [The format is based on Keep a Changelog.](#the-format-is-based-on-keep-a-changelog)
- [Table of Contents](#table-of-contents)
- [L1 Memory IFMAP Buffer Changelog](#l1-memory-ifmap-buffer-changelog)
  - [\[1.0.0\] - 2026-03-25](#100---2026-03-25)
    - [Added](#added)
    - [Fixed](#fixed)
- [L1 Memory Bias Buffer Changelog](#l1-memory-bias-buffer-changelog)
  - [\[1.0.0\] - 2026-03-24](#100---2026-03-24)
    - [Added](#added-1)
- [L1 Memory Weight Buffer Changelog](#l1-memory-weight-buffer-changelog)
  - [\[1.0.0\] - 2026-03-25](#100---2026-03-25-1)
    - [Added](#added-2)

---
# L1 Memory IFMAP Buffer Changelog

## [1.0.0] - 2026-03-25
### Added
* Initial release of the `l1memory_ifmap_buffer` module.
* Implemented FWFT Elastic FIFO with `win_start_ptr` for hardware backtracking.
* Shift Register FSM for 1D to 2D sliding window serialization.
* Diagonal Skew Engine for Systolic Array wavefront alignment.
* FC Mode bypass and strict Operand Isolation for dynamic power saving.
* Comprehensive self-checking testbench (`tb_l1memory_ifmap_buffer.sv`).

### Fixed
* Fixed 1-cycle shadow predictor misalignment in testbench (adjusted task offset to `current_cycle + 2`).
* Added missing `reload_i` pulse before Channel Switching tests to clear ghost pointers.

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
# L1 Memory Weight Buffer Changelog

## [1.0.0] - 2026-03-25
### Added
* Initial release of the `l1memory_weight_buffer` module.
* Implemented standard FWFT FIFO with explicit counter-based logic (`fifo_cnt`).
* Added `l1_weight_almost_full_o` with a configurable upper line (`DEPTH - 2`) for safe L2 DMA throttling.
* Integrated the Skew Engine (Wavefront Generator) with up to 15 stages of triangular pipeline delay.
* Added `fc_mode_i` to bypass the Skew Engine entirely for FC layers.
* Added `l1_weight_mask_i` at the `head_stage` for strict Operand Isolation and power saving.
* Fully self-checking testbench (`tb_l1memory_weight_buffer.sv`) with visual wavefront debugging tools.
