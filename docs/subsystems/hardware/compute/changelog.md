# Hardware/Compute/ChangeLog

---
# Table of Contents
- [Hardware/Compute/ChangeLog](#hardwarecomputechangelog)
- [Table of Contents](#table-of-contents)
- [Systolic PE Changelog](#systolic-pe-changelog)
  - [\[1.0.0\] - 2026-03-10](#100---2026-03-10)
    - [Added](#added)
- [Heterogeneous PE Changelog](#heterogeneous-pe-changelog)
    - [Added](#added-1)
- [16x16 Heterogeneous Systolic Array Top Changelog](#16x16-heterogeneous-systolic-array-top-changelog)
  - [\[1.1.0\] - 2026-03-29](#110---2026-03-29)
    - [Added](#added-2)
    - [Changed](#changed)
  - [\[1.0.0\] - 2026-03-09](#100---2026-03-09)
    - [Initial Release](#initial-release)
- [De-skew FIFOs Changelog](#de-skew-fifos-changelog)
  - [\[1.0.0\] - 2026-03-23](#100---2026-03-23)
    - [Added](#added-3)
- [Post-Processing \& Streaming Pooling Engine Changelog](#post-processing--streaming-pooling-engine-changelog)
  - [\[1.0.0\] - 2026-03-23](#100---2026-03-23-1)
    - [Added](#added-4)
- [Compute Subsystem Top Changelog](#compute-subsystem-top-changelog)
  - [\[1.1.0\] - 2026-04-05](#110---2026-04-05)
    - [Added](#added-5)
    - [Changed](#changed-1)
  - [\[1.0.0\] - 2026-03-29](#100---2026-03-29)
    - [Initial Release](#initial-release-1)

---
# Systolic PE Changelog

## [1.0.0] - 2026-03-10
### Added
* Initial release of the `conv_pe` (Systolic Processing Element).
* Implemented strict `valid`/`ready` stream synchronization (`fire` logic) for 2D wavefront alignment.
* Unified the `drain` and `preload` datapaths into a single vertical daisy-chain to reduce routing overhead.
* Integrated custom high-speed combinational `multiplier`.
* Multiplier includes `booth_encoder` (Radix-4), `wallace_tree` compressor, and `cla16` adder.
* Automated Scoreboard Testbench (`tb_conv_pe.sv`) with random traffic and heavy backpressure generation.
* 10,000-cycle randomized combinatorial testbench for the multiplier (`tb_multiplier.sv`).

---
# Heterogeneous PE Changelog

##[1.0.0] - 2026-03-23
### Added
* Initial release of the `fc_pe` (Heterogeneous Processing Element).
* Added `broadcast_feature` port for 1D Vector-Matrix multiplication in FC layers.
* Implemented Handshake Masking logic (`east_ready_masked`, etc.) to prevent deadlocks when downstream array columns are idle.
* Added Zero-Forcing to `dout_east` and `dout_south` during FC mode for robust operand isolation and power reduction.
* Inherited the high-speed combinatorial `multiplier` and unified `drain/preload` chain from `conv_pe`.
* Created dedicated testbench (`tb_fc_pe.sv`) to stress-test mode switching and simulated downstream blockages.

---
# 16x16 Heterogeneous Systolic Array Top Changelog

## [1.1.0] - 2026-03-29
### Added
- Implemented **Integrated Clock Gating (ICG)** for Columns 1-15.
- Added `clk_en_latch` to ensure glitch-free clock gating.
- Integrated `bias_serial_i` for top-down bias injection.

### Changed
- Refined the heterogeneous PE instantiation logic (Separation of `fc_pe` and `conv_pe`).
- Updated boundary mapping to use `stream_if` for improved code readability.

## [1.0.0] - 2026-03-09
### Initial Release
- Basic $16 \times 16$ grid instantiation.
- Implemented vertical daisy-chain for result draining.
- Support for West and North data entry.

---
# De-skew FIFOs Changelog

All notable changes to this project will be documented in this file.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [1.0.0] - 2026-03-23
### Added
* Initial release of the `deskew_fifo` module.
* Implemented inverse triangular delay matrix ($D_j = 15 - j$) using generate-based shift register chains.
* Consolidated 16 staggered `valid` inputs into a single, unified `valid` output strobe for downstream ease-of-use.
* Multi-threaded self-checking testbench (`tb_deskew_fifo.sv`) using `fork/join_none` to perfectly simulate overlapping systolic array wavefronts.

---
# Post-Processing & Streaming Pooling Engine Changelog

## [1.0.0] - 2026-03-23
### Added
* Initial release of the `post_process` wrapper (ReLU & Scale/Quantization).
* Initial release of the `streaming_pool` (SPE) engine.
* Implemented on-the-fly 2x2 Max and Average pooling.
* Created internal Line Buffer FSM for vertical row storage without L2 round-trips.
* Implemented strict Operand Isolation in the Pooling Engine to save dynamic power during Bypass Mode.
* Added Zero-Padding logic for the upper half of the output bus during active pooling.

---
# Compute Subsystem Top Changelog

## [1.1.0] - 2026-04-05
### Added
- Implemented Reverse-Order Bias Serialization logic.
- Added Systolic Draining Engine (staggered `drain_en_sys`).
- Integrated `deskew_fifo` for output vector synchronization.

### Changed
- Connected `systolic_top` East/South ready signals to `1'b1` to prevent logic stalls.
- Expanded PPU integration to support dynamic scaling (`shift_num_i`).

## [1.0.0] - 2026-03-29
### Initial Release
- Structural top-level wrapper for Systolic Array and PPU.

---
**Author:** Qiao Zhang
