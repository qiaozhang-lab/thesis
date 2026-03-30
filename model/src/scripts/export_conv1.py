'''
 @Author: Qiao Zhang
 @Date: 2025-12-18 21:09:26
 @LastEditTime: 2026-03-30 16:21:42
 @Description: Export Conv1 constants AND run Golden Model simulation to generate
               Pool1 output for Conv1 Verification and Conv2 Input.
 @FilePath: /thesis/model/src/scripts/export_conv1.py
'''

import torch
import torch.nn as nn
import sys
import os
import numpy as np

#==================== Configuration ==============
# 1. Quantization Setup (Q1.7 fixed point)
SCALE_BITS = 7
SCALE_FACTOR = 128.0 # 2^7
QUANT_SHIFT = 8      # PPU 右移位数 (RTL中的 shift_num_i)

# 2. Output Paths
CONV1_DIR = "../../../hardware/rtl/init_files/conv1"
CONV2_DIR = "../../../hardware/rtl/init_files/conv2"

for d in [CONV1_DIR, CONV2_DIR]:
    if not os.path.exists(d):
        os.makedirs(d)

# ================= Helper Functions =================
def to_fixed(value, scale):
    ''' Convert float to int8 with scaling and clamping '''
    scaled_val = value * scale
    int_val = int(round(scaled_val))
    return max(min(int_val, 127), -128)

def to_hex(val, width=8):
    ''' Convert Integer to Hex string (Handle 2's complement) '''
    mask = (1 << width) - 1
    return f"{(val & mask):0{width//4}x}"

def saturate_int8(val):
    ''' Hardware-like saturation for 8-bit signed '''
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

def write_hex_file(dir_path, filename, data_list):
    ''' Helper to write list of hex strings to file '''
    path = os.path.join(dir_path, filename)
    with open(path, 'w') as f:
        f.write("\n".join(data_list))
    print(f"Exported {filename} to {dir_path}")

# ================= Main Process =================
def main():
    # 1. Load Trained Model
    print("--- 1. Loading Model ---")
    device = torch.device("cpu")
    try:
        net.load_state_dict(torch.load("lenet_weights.pth", map_location=device))
        print("WARNING: Using random weights for demonstration.")
    except:
        w_tensor = torch.randn(6, 1, 5, 5)
        b_tensor = torch.randn(6)

    # ---------------------------------------------------------
    # 2. Export Conv1 Weights (Packed 48-bit)
    # ---------------------------------------------------------
    print("--- 2. Exporting Conv1 Weights & Bias ---")
    K, C, R, S = w_tensor.shape # 6, 1, 5, 5
    weight_hex_lines = []

    # 建立一个 numpy 数组用于后面的 Golden Model 计算
    np_weights = np.zeros((6, 5, 5), dtype=np.int32)

    for r in range(R):
        for s in range(S):
            line_hex = ""
            for k in range(K-1, -1, -1): # Ch5 down to Ch0
                val_float = w_tensor[k, 0, r, s].item()
                val_int = to_fixed(val_float, SCALE_FACTOR)
                np_weights[k, r, s] = val_int # 存入仿真矩阵
                line_hex += to_hex(val_int, 8)
            weight_hex_lines.append(line_hex)

    write_hex_file(CONV1_DIR, "conv1_weights.hex", weight_hex_lines)

    # Export Bias
    bias_hex_lines = []
    np_bias = np.zeros(6, dtype=np.int32)
    for k in range(K):
        val_float = b_tensor[k].item()
        val_int = int(round(val_float * (SCALE_FACTOR * SCALE_FACTOR)))
        np_bias[k] = val_int # 存入仿真矩阵
        bias_hex_lines.append(to_hex(val_int, 32))

    write_hex_file(CONV1_DIR, "conv1_bias.hex", bias_hex_lines)

    # ---------------------------------------------------------
    # 3. Export & Prepare Input Image
    # ---------------------------------------------------------
    print("--- 3. Exporting Input Image ---")
    img_np = np.zeros((28, 28), dtype=np.int32)
    img_hex_lines = []
    for y in range(28):
        for x in range(28):
            # 使用你要求的递增 Pattern
            val_int = (y * 28 + x) % 256
            # 模拟定点转换（如果输入已经是定点，直接赋值）
            img_np[y, x] = val_int
            img_hex_lines.append(to_hex(val_int, 8))

    write_hex_file(CONV1_DIR, "input_image.hex", img_hex_lines)

    # ---------------------------------------------------------
    # 4. Golden Model Simulation (Conv1 -> Pool1)
    # ---------------------------------------------------------
    print("--- 4. Running Golden Model Simulation ---")
    # Padding: 28x28 -> 32x32 (pad=2)
    padded_img = np.pad(img_np, ((2, 2), (2, 2)), 'constant', constant_values=0)

    # Convolution 28x28x6
    conv_out = np.zeros((28, 28, 6), dtype=np.int32)
    for k in range(6):
        for r in range(28):
            for c in range(28):
                window = padded_img[r:r+5, c:c+5]
                mac = np.sum(window * np_weights[k])
                # Add Bias -> ReLU -> Quantize
                val = mac + np_bias[k]
                val = max(0, val)
                val = val >> QUANT_SHIFT
                conv_out[r, c, k] = saturate_int8(val)

    # Max Pooling 28x28 -> 14x14
    pool_out = np.zeros((14, 14, 6), dtype=np.int8)
    for k in range(6):
        for r in range(14):
            for c in range(14):
                window = conv_out[r*2:r*2+2, c*2:c*2+2, k]
                pool_out[r, c, k] = np.max(window)

    # ---------------------------------------------------------
    # 5. Export Simulation Result (conv1_ofmap / conv2_ifmap)
    # ---------------------------------------------------------
    print("--- 5. Exporting Simulation Results ---")
    sim_hex_lines = []
    for r in range(14):
        for c in range(14):
            line_val = 0
            for k in range(6):
                # 每个通道占 8-bit, 拼接成 48-bit 长字
                # 顺序: CH5 CH4 CH3 CH2 CH1 CH0
                byte_val = int(pool_out[r, c, k]) & 0xFF
                line_val |= (byte_val << (k * 8))
            sim_hex_lines.append(f"{line_val:012x}")

    # 同时保存到两个地方
    write_hex_file(CONV1_DIR, "conv1_ofmap.hex", sim_hex_lines)
    write_hex_file(CONV2_DIR, "conv2_ifmap.hex", sim_hex_lines)

    print(f"\n✅ All process completed successfully.")

if __name__ == "__main__":
    main()
