'''
 @Author: Qiao Zhang
 @Date: 2026-03-30 19:38:49
 @LastEditTime: 2026-03-30 20:50:28
 @LastEditors: Qiao Zhang
 @Description:
 @FilePath: /thesis/verif/scripts/debug_fc3.py
'''
import numpy as np
import os

# ================= 配置区域 (FC3 - Final Layer) =================
QUANT_SHIFT = 8
IN_FEATURES = 84
OUT_FEATURES = 10
OUT_CHANNELS_PADDED = 16 # 1组 x 16
HAS_RELU = False # 最后一层通常不加 ReLU，保留负值进行 Softmax

RTL_DIR = "../../hardware/rtl/init_files/fc"
WEIGHTS_FILE = os.path.join(RTL_DIR, "fc3_weights.hex")
BIAS_FILE    = os.path.join(RTL_DIR, "fc3_bias.hex")
IFMAP_FILE   = os.path.join(RTL_DIR, "fc2_ofmap.hex") # 读取上一层输出
OUTPUT_DIR   = "golden_model_debug_fc3"

if not os.path.exists(OUTPUT_DIR): os.makedirs(OUTPUT_DIR)
# ===============================================================

def hex2signed(val, bits):
    if val & (1 << (bits - 1)): val -= (1 << bits)
    return val

def saturate_int8(val):
    return max(min(int(val), 127), -128)

def load_data():
    print(f"--- 1. Loading FC3 Data (In:{IN_FEATURES}, Out:{OUT_FEATURES}) ---")
    # 加载输入 (84行)
    ifmap = []
    with open(IFMAP_FILE, 'r') as f:
        for line in f:
            if line.strip(): ifmap.append(hex2signed(int(line.strip(), 16), 8))

    # 加载权重 (84 * 1 = 84行, 每行128-bit)
    weights = np.zeros((OUT_CHANNELS_PADDED, IN_FEATURES), dtype=np.int32)
    with open(WEIGHTS_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for i in range(IN_FEATURES):
            val = int(lines[i], 16)
            for k in range(16):
                byte = (val >> (k * 8)) & 0xFF
                weights[k, i] = hex2signed(byte, 8)

    # 加载偏置 (16行)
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
            f.write(f"Class {i:1d}: {val:8d}\n")
    print(f"   -> Saved {name}.txt")

def run_simulation():
    ifmap, weights, bias = load_data()

    # Stage 0: MAC
    mac_res = np.dot(weights[:OUT_FEATURES, :], ifmap)
    save_debug_fc("0_mac_only", mac_res)

    # Stage 1: Bias
    after_bias = mac_res + bias[:OUT_FEATURES]
    save_debug_fc("1_after_bias", after_bias)

    # Stage 2: ReLU (None for FC3)
    after_relu = after_bias

    # Stage 3: Quant (Shift 8 & Saturate)
    # 注意：即便没 ReLU，硬件 PPU 通常也会执行右移
    after_quant = np.array([saturate_int8(v >> QUANT_SHIFT) for v in after_relu], dtype=np.int8)
    save_debug_fc("3_after_quant_int8", after_quant)

    # 生成最终比对文件
    with open("python_fc3_golden_out.txt", "w") as f:
        for v in after_quant:
            f.write(f"{(v & 0xFF):02x}\n")

    # 打印预测结论
    prediction = np.argmax(after_quant)
    print("\n==========================================")
    print(f"🌟 Final Prediction: {prediction}")
    print(f"Logits (Quantized): {after_quant}")
    print("==========================================")

if __name__ == "__main__":
    run_simulation()
