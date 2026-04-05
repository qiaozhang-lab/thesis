# Hardware/Core/Simulation

- - -
# Table of Contents
- [Hardware/Core/Simulation](#hardwarecoresimulation)
- [Table of Contents](#table-of-contents)
- [Simulation and Verification](#simulation-and-verification)
  - [End-to-End Network Inference Strategy](#end-to-end-network-inference-strategy)
    - [Verification Flow](#verification-flow)
  - [Testbench Architecture](#testbench-architecture)
    - [1. Intelligent Monitors](#1-intelligent-monitors)
    - [2. IRQ Handshaking](#2-irq-handshaking)
    - [3. Watchdog Timer](#3-watchdog-timer)
  - [Artifact Export \& Golden Matching](#artifact-export--golden-matching)
  - [Critical Waveform Signals to Monitor](#critical-waveform-signals-to-monitor)

- - -
# Simulation and Verification

## End-to-End Network Inference Strategy
The verification environment (`tb_core_top.sv`) executes a full-stack, hardware-accelerated inference of a LeNet-5-style Convolutional Neural Network on the MNIST (28x28) dataset. This ensures that all subsystems (Control, Memory, and Compute) function cohesively across diverse computational phases.

### Verification Flow
1. **CONV1 Phase (Spatial Extraction):**
   - **Task:** 5x5 convolution, 6 output channels.
   - **Focus:** Tests input padding, L2 DMA IFMap loading, and double-buffering (Ping-Pong).
   - **Mechanisms:** The CPU schedules tiled execution, overlapping DMA feature loading with systolic array computation to verify the Decoupled Access-Execute (DAE) architecture.

2. **CONV2 Phase (3D Volume Processing):**
   - **Task:** 5x5 convolution, 16 output channels.
   - **Focus:** Tests inter-layer data dependency and Multi-IC (3D Conv) barrier logic.
   - **Mechanisms:** Takes the pooled output of CONV1, feeds it back into the IFMap buffer, and verifies the hardware's ability to accumulate partial sums across input channel boundaries without host intervention.

3. **FC1 & FC2 Phases (Flattening & Dense Layers):**
   - **Task:** Dimensionality reduction (120 neurons -> 84 neurons).
   - **Focus:** Verifies hardware-aware tensor flattening (CHW to 1D) and "FC Mode" execution.
   - **Mechanisms:** The testbench locks the IFMap read multiplexer to a single bank and restricts valid output extraction to Column 0. This tests the array's ability to bypass spatial pooling and execute pure Vector-Matrix multiplications.

4. **FC3 Phase (Classification Logits):**
   - **Task:** Final 10-class output.
   - **Focus:** Verifies dynamic hardware configuration toggling.
   - **Mechanisms:** The testbench explicitly disables the hardware ReLU function (`sys_has_relu = 1'b0`) for this layer to preserve the raw negative/positive logit values required for Softmax classification.

## Testbench Architecture

### 1. Intelligent Monitors
Instead of relying solely on the final DMA egress port, the testbench employs phase-aware monitors:
- **CONV Monitor:** Hooks into `u_csu.pool_valid_w` and `pool_oc_idx` to reconstruct the 3D output tensors spatially.
- **FC Monitor:** A strict Column-0 listener that captures the sequential output of the vertical drain daisy-chain, automatically trimming invalid/dummy neuron padding.

### 2. IRQ Handshaking
The testbench utilizes a strict interrupt-driven control loop. After configuring the CSRs and setting the `START` bit (`0x00`), the testbench suspends the active thread using `wait(irq == 1'b1)` and acknowledges it via Write-1-to-Clear (`0x04`), accurately mimicking a real-world Linux/RTOS device driver.

### 3. Watchdog Timer
A 2ms (`2ms`) parallel watchdog thread runs during the simulation. If the FSM deadlocks at an IC barrier or memory handshake, the watchdog forcefully terminates the simulation to prevent infinite hangs.

## Artifact Export & Golden Matching
Upon completion of the network, the `export_results()` task generates a series of synchronized `.hex` files:
- `tb_conv1_ofmap.hex`
- `tb_conv2_ofmap.hex`
- `tb_fc1_ofmap.hex`, `tb_fc2_ofmap.hex`, `tb_fc3_ofmap.hex`

These files represent the bit-accurate hardware outputs and are designed to be directly compared (e.g., via a Python script) against a PyTorch/TensorFlow golden reference model that has been identically quantized.

## Critical Waveform Signals to Monitor
- `u_core.u_csu.irq_o`: Verify that interrupts are pulsed cleanly at the end of each tile.
- `u_core.u_csu.cfg.gctrl[1]`: Ensure this bit toggles correctly when transitioning from CONV2 to FC1.
- `dma_ext_wdata[0]`: During FC phases, monitor this specific column to ensure valid neuron outputs are streaming out correctly.
