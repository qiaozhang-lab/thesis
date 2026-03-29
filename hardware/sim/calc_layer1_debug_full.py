#!/usr/bin/env python3
# -*- coding: utf-8 -*
'''
 @Author: Qiao Zhang
 @Date: 2026-03-22 22:20:24
 @LastEditTime: 2026-03-22 22:28:21
 @LastEditors: Qiao Zhang
 @Description: Layer 1 (MNIST) Golden Data Generator for Hardware Testbench.
               Input: 28x28, Kernel: 5x5, C_in: 1, C_out: 16 (Array Height).
               Generates AXI-width packed .hex files.
 @FilePath: /thesis/hardware/sim/calc_layer1_debug_full.py
'''

import os
import numpy as np

# Create directory for debug data
output_dir = "debug_data_l1"
os.makedirs(output_dir, exist_ok=True)

# Parameters
img_h, img_w = 28, 28
k = 5
c_in = 1
c_out = 16 # Mapped to ARRAY_H
out_h = img_h - k + 1 # 24
out_w = img_w - k + 1 # 24
shift_num = 2 # Quantization shift

# 1. Generate Deterministic Data (Avoid large randoms to prevent int8 overflow)
np.random.seed(42)
ifmap = np.random.randint(-10, 10, size=(c_in, img_h, img_w)).astype(np.int8)
weight = np.random.randint(-5, 5, size=(c_out, c_in, k, k)).astype(np.int8)
bias = np.random.randint(-100, 100, size=(c_out,)).astype(np.int32)

# 2. Mathematical Convolution (Output-Stationary MAC)
ofmap_raw = np.zeros((c_out, out_h, out_w), dtype=np.int32)
for oc in range(c_out):
    for oh in range(out_h):
        for ow in range(out_w):
            mac = bias[oc]
            for ic in range(c_in):
                mac += np.sum(
                    ifmap[ic, oh:oh+k, ow:ow+k] * weight[oc, ic, :, :]
                )
            ofmap_raw[oc, oh, ow] = mac

# 3. Post-Processing (Shift + ReLU)
ofmap_quant = np.right_shift(ofmap_raw, shift_num)
ofmap_quant = np.maximum(0, ofmap_quant).astype(np.int8) # ReLU

# =====================================================================
# 4. Dump to Hex Files (Packed to match Hardware AXI Width)
# =====================================================================

def dump_hex(filename, data_array, bytes_per_line):
    # Flatten array to 1D bytes
    flat_bytes = data_array.flatten().view(np.uint8)
    padding = (bytes_per_line - (len(flat_bytes) % bytes_per_line)) % bytes_per_line
    padded_bytes = np.pad(flat_bytes, (0, padding), 'constant')

    with open(os.path.join(output_dir, filename), 'w') as f:
        for i in range(0, len(padded_bytes), bytes_per_line):
            # Reverse bytes for SystemVerilog little-endian memory reading
            chunk = padded_bytes[i:i+bytes_per_line][::-1]
            hex_str = ''.join(f'{b:02x}' for b in chunk)
            f.write(hex_str + '\n')

# IFMap: 16 bytes per line (BANK_NUM_W * INT_W)
dump_hex("ifmap.hex", ifmap, 16)

# Weight: 16 bytes per line (ARRAY_H * INT_W)
# Flatten weight so that each cycle (K*K*C_in) has 16 channels' weights
weight_reshaped = weight.transpose(1, 2, 3, 0).flatten()
dump_hex("weight.hex", weight_reshaped, 16)

# Bias: 64 bytes per line (ARRAY_H * ACC_W = 16 * 4 bytes)
dump_hex("bias.hex", bias, 64)

# Golden OFMap (for testing later)
dump_hex("ofmap_golden.hex", ofmap_quant.transpose(1, 2, 0), 16)

print(f"✅ Success: Generated debug files in './{output_dir}/'")
print(f"   - IFMap: {ifmap.shape} -> ifmap.hex")
print(f"   - Weight: {weight.shape} -> weight.hex")
print(f"   - Bias: {bias.shape} -> bias.hex")
print(f"   - Output: {ofmap_quant.shape} -> ofmap_golden.hex")
