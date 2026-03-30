'''
 @Author: Qiao Zhang
 @Date: 2026-03-30 19:37:57
 @LastEditTime: 2026-03-30 20:49:12
 @LastEditors: Qiao Zhang
 @Description:
 @FilePath: /thesis/verif/scripts/debug_fc2.py
'''
import numpy as np
import os

# ================= 配置区域 (FC2) =================
QUANT_SHIFT = 8
IN_FEATURES = 120
OUT_FEATURES = 84
OUT_CHANNELS_PADDED = 96 # 6组 x 16
HAS_RELU = True

RTL_DIR = "../../hardware/rtl/init_files/fc"
WEIGHTS_FILE = os.path.join(RTL_DIR, "fc2_weights.hex")
BIAS_FILE    = os.path.join(RTL_DIR, "fc2_bias.hex")
IFMAP_FILE   = os.path.join(RTL_DIR, "fc1_ofmap.hex") # 读取上一层输出
OUTPUT_DIR   = "golden_model_debug_fc2"

if not os.path.exists(OUTPUT_DIR): os.makedirs(OUTPUT_DIR)
# =================================================

def hex2signed(val, bits):
    if val & (1 << (bits - 1)): val -= (1 << bits)
    return val

def saturate_int8(val):
    return max(min(int(val), 127), -128)

def load_data():
    print(f"--- 1. Loading FC2 Data (In:{IN_FEATURES}, Out:{OUT_FEATURES}) ---")
    # 加载输入 (120行)
    ifmap = []
    with open(IFMAP_FILE, 'r') as f:
        for line in f:
            if line.strip(): ifmap.append(hex2signed(int(line.strip(), 16), 8))

    # 加载权重 (120 * 6 = 720行, 每行128-bit)
    num_groups = (OUT_FEATURES + 15) // 16
    weights = np.zeros((OUT_CHANNELS_PADDED, IN_FEATURES), dtype=np.int32)
    with open(WEIGHTS_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for g in range(num_groups):
            for i in range(IN_FEATURES):
                val = int(lines[g * IN_FEATURES + i], 16)
                for k in range(16):
                    byte = (val >> (k * 8)) & 0xFF
                    weights[g * 16 + k, i] = hex2signed(byte, 8)

    # 加载偏置 (96行)
    bias = []
    with open(BIAS_FILE, 'r') as f:
        for line in f:
            if line.strip(): bias.append(hex2signed(int(line.strip(), 16), 32))

    return np.array(ifmap), weights, np.array(bias)

def save_debug_fc(name, data):
    filepath = os.path.join(OUTPUT_DIR, f"{name}.txt")
    with open(filepath, "w") as f:
        f.write(f"# Shape: {len(data)}\n")
        for i, val in enumerate(data):
            f.write(f"Neuron {i:3d}: {val:8d}\n")
    print(f"   -> Saved {name}.txt")

def run_simulation():
    ifmap, weights, bias = load_data()

    # Stage 0: MAC
    mac_res = np.dot(weights[:OUT_FEATURES, :], ifmap)
    save_debug_fc("0_mac_only", mac_res)

    # Stage 1: Bias
    after_bias = mac_res + bias[:OUT_FEATURES]
    save_debug_fc("1_after_bias", after_bias)

    # Stage 2: ReLU
    after_relu = np.maximum(0, after_bias) if HAS_RELU else after_bias
    save_debug_fc("2_after_relu", after_relu)

    # Stage 3: Quant (Shift 8 & Saturate)
    after_quant = np.array([saturate_int8(v >> QUANT_SHIFT) for v in after_relu], dtype=np.int8)
    save_debug_fc("3_after_quant_int8", after_quant)

    # 生成最终比对文件及供 FC3 使用的输入
    with open("python_fc2_golden_out.txt", "w") as f:
        for v in after_quant:
            f.write(f"{(v & 0xFF):02x}\n")

    # 同步更新到 init_files/fc 目录下，以便下一级脚本读取
    with open(os.path.join(RTL_DIR, "fc2_ofmap.hex"), 'w') as f:
        for v in after_quant:
            f.write(f"{(v & 0xFF):02x}\n")

    print("\n✅ FC2 Golden Model Done. Generated fc2_ofmap.hex")

if __name__ == "__main__":
    run_simulation()
