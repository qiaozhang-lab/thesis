'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Architecture)
 @Date: 2026-04-02
 @Description: 对齐硬件签名的 Conv1 导出脚本。
               1. 将 IFMap 视为 Signed Int8 参与运算。
               2. 严格执行硬件 PPU (Post-Processing Unit) 顺序。
               3. 输出 Hex 适配 16x16 阵列的 6-OC 映射。
'''

import torch
import torch.nn as nn
import os
import numpy as np
import sys

# ==================== 1. 全局配置 ====================
SCALE_FACTOR = 128.0   # Q1.7 缩放因子
QUANT_SHIFT  = 8       # 硬件右移位数 (shift_num_i)

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

# 硬件初始化文件存放路径
CONV1_DIR = "../../../hardware/rtl/init_files/conv1"
CONV2_DIR = "../../../hardware/rtl/init_files/conv2"

for d in [CONV1_DIR, CONV2_DIR]:
    if not os.path.exists(d):
        os.makedirs(d)

# ==================== 2. 硬件模拟工具函数 ====================
def to_fixed(value, scale):
    ''' 将浮点权重转换为 Q1.7 有符号定点数 '''
    scaled_val = value * scale
    int_val = int(round(scaled_val))
    return max(min(int_val, 127), -128)

def to_hex(val, width=8):
    ''' 生成适配 Verilog $readmemh 的补码 Hex '''
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    ''' 模拟硬件 8-bit 有符号饱和截断 '''
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

# ==================== 3. 主流程 ====================
def main():
    print("--- 1. Loading Model ---")
    device = torch.device("cpu")
    from LeNet5 import LeNet5
    net = LeNet5()

    weight_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    if os.path.exists(weight_path):
        net.load_state_dict(torch.load(weight_path, map_location=device, weights_only=True))
        print(f"Loaded weights from {weight_path}")
    else:
        print("WARNING: Using random weights (pth not found).")

    net.eval()
    w_tensor = net.features[0].weight.data # (6, 1, 5, 5)
    b_tensor = net.features[0].bias.data   # (6)

    # ---------------------------------------------------------
    # 2. 导出 Conv1 权重 (48-bit Packed for 6 OC)
    # ---------------------------------------------------------
    print("--- 2. Exporting Weights & Bias ---")
    K, C, R, S = w_tensor.shape # 6, 1, 5, 5
    weight_hex_lines = []
    np_weights = np.zeros((K, R, S), dtype=np.int32)

    for r in range(R):
        for s in range(S):
            line_hex = ""
            # 按照硬件通道顺序拼接: CH5 CH4 CH3 CH2 CH1 CH0
            for k in range(K-1, -1, -1):
                val_f = w_tensor[k, 0, r, s].item()
                val_i = to_fixed(val_f, SCALE_FACTOR)
                np_weights[k, r, s] = val_i
                line_hex += to_hex(val_i, 8)
            weight_hex_lines.append(line_hex)

    with open(os.path.join(CONV1_DIR, "conv1_weights.hex"), "w") as f:
        f.write("\n".join(weight_hex_lines))

    # 导出偏置 (32-bit)
    bias_hex_lines = []
    np_bias = np.zeros(K, dtype=np.int32)
    for k in range(K):
        val_f = b_tensor[k].item()
        # 偏置缩放应为 Input_Scale(1) * Weight_Scale(128)
        # 这里为了配合后续较大的 QUANT_SHIFT，采用 128*128
        val_i = int(round(val_f * (SCALE_FACTOR * SCALE_FACTOR)))
        np_bias[k] = val_i
        bias_hex_lines.append(to_hex(val_i, 32))

    with open(os.path.join(CONV1_DIR, "conv1_bias.hex"), "w") as f:
        f.write("\n".join(bias_hex_lines))

    # ---------------------------------------------------------
    # 3. 导出输入图像 (生成 0-255 Ramp Pattern)
    # ---------------------------------------------------------
    print("--- 3. Exporting Input Image ---")
    img_np = np.zeros((28, 28), dtype=np.int32)
    img_hex_lines = []
    for y in range(28):
        for x in range(28):
            val = (y * 28 + x) % 256
            img_np[y, x] = val
            img_hex_lines.append(to_hex(val, 8))

    with open(os.path.join(CONV1_DIR, "input_image.hex"), "w") as f:
        f.write("\n".join(img_hex_lines))

    # ---------------------------------------------------------
    # 4. Golden Model 仿真 (核心：对齐硬件 signed 逻辑)
    # ---------------------------------------------------------
    print("--- 4. Running Golden Model Simulation ---")

    # 【对齐 1】：硬件读取 din_north 时是 signed [7:0]
    # 我们必须将 img_np 中的 128-255 映射为 -128 到 -1
    img_signed = img_np.copy().astype(np.int32)
    img_signed[img_signed > 127] -= 256

    # Padding: 28x28 -> 32x32
    padded_img = np.pad(img_signed, ((2, 2), (2, 2)), 'constant', constant_values=0)

    conv_out = np.zeros((28, 28, K), dtype=np.int32)
    for k in range(K):
        for r in range(28):
            for c in range(28):
                # 提取 5x5 窗口
                window = padded_img[r:r+5, c:c+5]
                # 计算卷积
                mac = np.sum(window * np_weights[k])
                # PPU: Add Bias -> ReLU -> Shift
                val = mac + np_bias[k]

                # 【对齐 2】：根据硬件 PPU 顺序模拟
                val = max(0, val)            # ReLU
                val = val >> QUANT_SHIFT     # 右移量化

                conv_out[r, c, k] = saturate_int8(val)

    # Max Pooling 28x28 -> 14x14
    pool_out = np.zeros((14, 14, K), dtype=np.int8)
    for k in range(K):
        for r in range(14):
            for c in range(14):
                window = conv_out[r*2:r*2+2, c*2:c*2+2, k]
                pool_out[r, c, k] = np.max(window)

    # ---------------------------------------------------------
    # 5. 导出结果 (用于 RTL 比对)
    # ---------------------------------------------------------
    print("--- 5. Exporting Simulation Results ---")
    sim_hex_lines = []
    for r in range(14):
        for c in range(14):
            line_val = 0
            for k in range(K):
                # 将 6 个通道拼接为 48-bit
                byte_val = int(pool_out[r, c, k]) & 0xFF
                line_val |= (byte_val << (k * 8))
            sim_hex_lines.append(f"{line_val:012x}")

    with open(os.path.join(CONV1_DIR, "conv1_ofmap.hex"), "w") as f:
        f.write("\n".join(sim_hex_lines))
    with open(os.path.join(CONV2_DIR, "conv2_ifmap.hex"), "w") as f:
        f.write("\n".join(sim_hex_lines))

    print(f"\n✅ All process completed. Files in {CONV1_DIR}")

if __name__ == "__main__":
    main()
