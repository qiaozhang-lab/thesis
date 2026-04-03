'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Array)
 @Date: 2026-04-02
 @Description: 1. 导出 Conv2 权重 (128-bit) 与 偏置 (32-bit)。
               2. 加载 Pool1 输出 (conv2_ifmap.hex)，确保符号位对齐。
               3. 运行 3D 卷积 Golden Model (ReLU -> Shift 顺序)。
'''
import torch
import numpy as np
import os
import sys

# ==================== 1. 配置区域 ====================
SCALE_W = 128.0
SCALE_B = 128.0 * 128.0
QUANT_SHIFT = 8
KERNEL_SIZE = 5
IN_CHANNELS = 6
OUT_CHANNELS = 16
INPUT_H, INPUT_W = 14, 14

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

OUTPUT_DIR = "../../../hardware/rtl/init_files/conv2"
IFMAP_FILE = os.path.join(OUTPUT_DIR, "conv2_ifmap.hex")

if not os.path.exists(OUTPUT_DIR):
    os.makedirs(OUTPUT_DIR)

# ==================== 2. 辅助函数 ====================
def hex2signed(val, bits):
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def to_hex(val, width):
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

# ==================== 3. 主逻辑 ====================
def export_conv2():
    print("--- 1. Loading Model & Input Data ---")

    # 安全加载模型
    weights_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    try:
        # 加入 weights_only=True 消除警告
        state_dict = torch.load(weights_path, map_location='cpu', weights_only=True)
        # Conv2 在 features.3
        w = state_dict['features.3.weight'].numpy() # [16, 6, 5, 5]
        b = state_dict['features.3.bias'].numpy()   # [16]
        print(f"Loaded weights from: {weights_path}")
    except Exception as e:
        print(f"Warning: Loading failed ({e}), using random weights.")
        w = np.random.randn(16, 6, 5, 5)
        b = np.random.randn(16)

    # 加载输入特征图 (14x14x6)，并处理有符号符号位
    ifmap = np.zeros((INPUT_H, INPUT_W, IN_CHANNELS), dtype=np.int32)
    if os.path.exists(IFMAP_FILE):
        with open(IFMAP_FILE, 'r') as f:
            lines = [l.strip() for l in f if l.strip()]
            for idx, line in enumerate(lines):
                r, c = idx // INPUT_W, idx % INPUT_W
                val = int(line, 16)
                for ic in range(IN_CHANNELS):
                    # 从 48-bit hex 中提取每个通道的 8-bit
                    byte = (val >> (ic * 8)) & 0xFF
                    ifmap[r, c, ic] = hex2signed(byte, 8)
        print(f"Loaded Input: {IFMAP_FILE}")
    else:
        print(f"Error: {IFMAP_FILE} missing! Run export_conv1.py first.")
        return

    # --- 2. 导出权重与偏置 ---
    print("--- 2. Exporting Constants ---")
    # 权重布局：150行 (IC * KH * KW)，每行 128-bit (OC15..OC0)
    weight_hex = []
    np_w = np.zeros((OUT_CHANNELS, IN_CHANNELS, 5, 5), dtype=np.int32)

    for ic in range(IN_CHANNELS):
        for r in range(5):
            for s in range(5):
                line_val = 0
                for oc in range(OUT_CHANNELS):
                    fixed_w = int(round(w[oc, ic, r, s] * SCALE_W))
                    fixed_w = max(min(fixed_w, 127), -128)
                    np_w[oc, ic, r, s] = fixed_w
                    # 拼接 16 个 OC 成为 128-bit
                    line_val |= ((fixed_w & 0xFF) << (oc * 8))
                weight_hex.append(f"{line_val:032x}")

    with open(os.path.join(OUTPUT_DIR, "conv2_weights.hex"), "w") as f:
        f.write("\n".join(weight_hex))

    # 偏置：16行 (对应 16 个 OC)，每行 32-bit
    bias_hex = []
    np_b = np.zeros(OUT_CHANNELS, dtype=np.int32)
    for oc in range(OUT_CHANNELS):
        fixed_b = int(round(b[oc] * SCALE_B))
        np_b[oc] = fixed_b
        bias_hex.append(to_hex(fixed_b, 32))

    with open(os.path.join(OUTPUT_DIR, "conv2_bias.hex"), "w") as f:
        f.write("\n".join(bias_hex))

    # --- 3. Golden Model 仿真 (3D Conv) ---
    print("--- 3. Running Golden Model Simulation ---")
    out_h, out_w = INPUT_H - KERNEL_SIZE + 1, INPUT_W - KERNEL_SIZE + 1 # 10x10
    conv_res = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)

    for oc in range(OUT_CHANNELS):
        for r in range(out_h):
            for c in range(out_w):
                # 3D 卷积累加：[5, 5, 6] 区域与 [5, 5, 6] 卷积核做点积
                region = ifmap[r:r+5, c:c+5, :]       # 输入窗口
                kernel = np_w[oc].transpose(1, 2, 0) # 对应输出通道的权重
                mac = np.sum(region * kernel)

                # PPU 处理: Bias -> ReLU -> Shift
                val = mac + np_b[oc]
                val = max(0, val)          # ReLU
                val = val >> QUANT_SHIFT   # 量化右移
                conv_res[r, c, oc] = saturate_int8(val)

    # Max Pooling 10x10 -> 5x5
    pool_res = np.zeros((5, 5, OUT_CHANNELS), dtype=np.int8)
    for oc in range(OUT_CHANNELS):
        for r in range(5):
            for c in range(5):
                window = conv_res[r*2:r*2+2, c*2:c*2+2, oc]
                pool_res[r, c, oc] = np.max(window)

    # --- 4. 导出仿真结果 ---
    print("--- 4. Exporting Results ---")
    # 供 FC 层使用的 Hex (每行 16通道拼接, 128-bit)
    sim_hex = []
    for r in range(5):
        for c in range(5):
            line_val = 0
            for oc in range(OUT_CHANNELS):
                line_val |= ((int(pool_res[r, c, oc]) & 0xFF) << (oc * 8))
            sim_hex.append(f"{line_val:032x}")

    with open(os.path.join(OUTPUT_DIR, "conv2_ofmap.hex"), "w") as f:
        f.write("\n".join(sim_hex))


    print(f"\n✅ All process completed. Files in {OUTPUT_DIR}")

if __name__ == "__main__":
    export_conv2()
