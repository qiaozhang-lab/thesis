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
  - [\[1.0.0\] - 2026-03-23](#100---2026-03-23)
    - [Added](#added-2)
  - [\[1.0.1\] - 2026-03-13](#101---2026-03-13)
    - [Added](#added-3)
- [De-skew FIFOs Changelog](#de-skew-fifos-changelog)
  - [\[1.0.0\] - 2026-03-23](#100---2026-03-23-1)
    - [Added](#added-4)
- [Post-Processing \& Streaming Pooling Engine Changelog](#post-processing--streaming-pooling-engine-changelog)
  - [\[1.0.0\] - 2026-03-23](#100---2026-03-23-2)
    - [Added](#added-5)
- [Compute Subsystem Top Changelog](#compute-subsystem-top-changelog)
  - [\[1.0.0\] - 2026-03-24](#100---2026-03-24)
    - [Added](#added-6)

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

## [1.0.0] - 2026-03-23
### Added
* Initial release of the `systolic_top` module.
* Instantiated 16x16 PE mesh (256 MAC units total).
* Introduced Heterogeneous Architecture: Col 0 utilizes `fc_pe`, Cols 1-15 utilize `conv_pe`.
* Added glitch-free Integrated Clock Gating (ICG) to power-down Cols 1-15 during FC Mode.
* Replaced traditional wide 2D broadcast buses with a vertical 32-bit daisy-chain (`drain_chain`) for highly routable Bias preloading and Result draining.
* fully interconnected all PEs using `stream_if` valid/ready handshaking.

## [1.0.1] - 2026-03-13
### Added
* Completed top-level integration testbench (`tb_systolic_top.sv`).
* Added `drain_and_capture` verification task for serial-to-parallel matrix reconstruction.
* Added Test Case for Clock Gating validation (verifying Column 0 functionality while gated columns hold state).
* Verified signed arithmetic propagation across the 16x16 grid for CONV operations.
*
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

## [1.0.0] - 2026-03-24
### Added
* Initial release of the `compute_top` ultimate wrapper.
* Integrated `systolic_top`, `post_process`, `deskew_fifo`, and `streaming_pool`.
* Added **Serial Bias Preloading FSM** to serialize 512-bit bias vectors into a 16-cycle injection stream, greatly easing top-level routing congestion.
* Added **Systolic Draining Engine** (`drain_en_sys`) to stagger the extraction of MAC results, perfectly tracking the diagonal systolic wavefront.
* Connected `drain_en_sys` directly to `deskew_valid_in` for seamless post-processing synchronization.
* Authored `tb_compute_top.sv` with Back-to-Back, Mode-Swapping, and Streaming Pooling stress tests.
