# Hardware/Core/Development

- - -
# Table of Contents
- [Hardware/Core/Development](#hardwarecoredevelopment)
- [Table of Contents](#table-of-contents)
- [Core Developer \& Integrator Guide](#core-developer--integrator-guide)
  - [🚨 Critical Hardware Traps (Pitfalls)](#-critical-hardware-traps-pitfalls)
    - [1. Cumulative Memory Latency](#1-cumulative-memory-latency)
    - [2. The "Reverse-Order" Bias Injection](#2-the-reverse-order-bias-injection)
    - [3. Floating Boundary Ready Signals](#3-floating-boundary-ready-signals)
    - [4. Interrupt Polling vs. IRQ](#4-interrupt-polling-vs-irq)
  - [🛠 Integration Note: Data Alignment](#-integration-note-data-alignment)


- - -
# Core Developer & Integrator Guide

## 🚨 Critical Hardware Traps (Pitfalls)

### 1. Cumulative Memory Latency
**Rule:** Account for 2 cycles of delay from L2 AGU trigger to L1 Wavefront emergence.
**Why:** The L2 output is registered (1 cycle) and the L1 FWFT stage/Skew engine adds a setup cycle. The `csu_main_fsm` is tuned for this, but if modifying the memory subsystem, ensure this pipeline is preserved.

### 2. The "Reverse-Order" Bias Injection
**Rule:** When filling Bias L2 via DMA, use the scalar port.
**Why:** The compute core serializes the bias vector. To ensure the correct bias reaches the correct row, the AGU fetches and the Compute top injects them in reverse (Index 15 down to 0).

### 3. Floating Boundary Ready Signals
**Rule:** The West and North "Ready" signals from the Compute Subsystem are intentionally left unconnected in `core_top`.
**Why:** The L1 buffers are designed as "Elastic Proxies". They provide data only when valid and assume the array (driven by the CSU FSM) will consume it. If adding backpressure from the PE array, these ports must be re-routed.

### 4. Interrupt Polling vs. IRQ
**Rule:** Software should polling `0x04[0]` (Busy) for task synchronization, but use `irq_o` for OS-level event handling.
**Why:** The `irq_o` signal is a high-speed pulse. If the CPU interrupt controller is slow, the software might miss a tile completion event; the Busy bit in the CSR is a level-based status that is more robust for polling.

## 🛠 Integration Note: Data Alignment
Weights and IFMaps must be pre-formatted in DRAM such that they can be read as contiguous vectors by the System DMA before being pushed into the L2 Filling ports.
