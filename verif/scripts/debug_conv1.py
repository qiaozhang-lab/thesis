import numpy as np
import os

# ================= 配置区域 (请与 RTL 参数保持一致) =================
QUANT_SHIFT = 8    # 右移 8 位
INPUT_H, INPUT_W = 28, 28
PADDING = 2        # 28x28 -> 32x32
KERNEL_SIZE = 5
OUT_CHANNELS = 6   # Conv1 输出 6 个通道

# 文件路径
RTL_DIR = "../../hardware/rtl/init_files/conv1"
WEIGHTS_FILE = os.path.join(RTL_DIR, "conv1_weights.hex")
BIAS_FILE    = os.path.join(RTL_DIR, "conv1_bias.hex")
IMAGE_FILE   = os.path.join(RTL_DIR, "input_image.hex")
OUTPUT_DIR   = "golden_model_debug_conv1"

if not os.path.exists(OUTPUT_DIR):
    os.makedirs(OUTPUT_DIR)
# ===================================================================

def hex2signed(val, bits):
    """处理补码，将 Hex 转换为有符号整数"""
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def saturate_int8(val):
    """模拟硬件 PPU 的 8-bit 有符号饱和截断"""
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

def load_data():
    print("--- 1. Loading Input Data ---")
    # 1. 加载图像 (8-bit)
    img_raw = []
    with open(IMAGE_FILE, 'r') as f:
        for line in f:
            if line.strip(): img_raw.append(int(line.strip(), 16))
    img = np.array(img_raw, dtype=np.int32).reshape(INPUT_H, INPUT_W)

    # 2. 加载权重 (48-bit, 包含 6 个通道的 8-bit 权重)
    w_raw = [[] for _ in range(OUT_CHANNELS)]
    with open(WEIGHTS_FILE, 'r') as f:
        for line in f:
            if line.strip():
                val = int(line.strip(), 16)
                for k in range(OUT_CHANNELS):
                    byte = (val >> (k * 8)) & 0xFF
                    w_raw[k].append(hex2signed(byte, 8))
    weights = np.array(w_raw).reshape(OUT_CHANNELS, KERNEL_SIZE, KERNEL_SIZE)

    # 3. 加载偏置 (32-bit signed)
    bias = []
    with open(BIAS_FILE, 'r') as f:
        for line in f:
            if line.strip():
                bias.append(hex2signed(int(line.strip(), 16), 32))
    bias = np.array(bias[:OUT_CHANNELS], dtype=np.int32)

    return img, weights, bias

def save_debug_tensor(name, tensor):
    """保存 Tensor 到文件: 每一行代表一个像素位置的所有 6 个通道值"""
    filepath = os.path.join(OUTPUT_DIR, f"{name}.txt")
    h, w, c = tensor.shape
    with open(filepath, "w") as f:
        f.write(f"# Shape: {h}x{w}x{c}\n")
        for r in range(h):
            for col in range(w):
                line = " ".join([str(tensor[r, col, k]) for k in range(c)])
                f.write(line + "\n")
    print(f"   -> Saved {name}.txt")

def run_simulation():
    img, weights, bias = load_data()

    # 1. Padding (28x28 -> 32x32)
    padded_img = np.pad(img, ((PADDING, PADDING), (PADDING, PADDING)), 'constant', constant_values=0)

    # 输出尺寸 (32-5+1) = 28
    out_h, out_w = 28, 28

    # 初始化中间层矩阵
    mac_only    = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_bias  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_relu  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_quant = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int8)

    print("--- 2. Computing Convolution Stages ---")
    for k in range(OUT_CHANNELS):
        kernel = weights[k]
        b = bias[k]
        for r in range(out_h):
            for c in range(out_w):
                # 提取 5x5 窗口
                window = padded_img[r:r+KERNEL_SIZE, c:c+KERNEL_SIZE]

                # --- [Stage 0: Systolic MAC] ---
                mac_val = np.sum(window * kernel)
                mac_only[r, c, k] = mac_val

                # --- [Stage 1: Add Bias] ---
                val_b = mac_val + b
                after_bias[r, c, k] = val_b

                # --- [Stage 2: ReLU] ---
                val_relu = max(0, val_b)
                after_relu[r, c, k] = val_relu

                # --- [Stage 3: Quantization] ---
                # 算术右移 + 饱和截断
                val_shifted = val_relu >> QUANT_SHIFT
                after_quant[r, c, k] = saturate_int8(val_shifted)

    # 保存 32-bit 的中间结果
    save_debug_tensor("0_mac_only", mac_only)
    save_debug_tensor("1_after_bias", after_bias)
    save_debug_tensor("2_after_relu", after_relu)
    # 保存 8-bit 的 PPU 输出
    save_debug_tensor("3_after_quant_int8", after_quant)

    # --- [Stage 4: Max Pooling] ---
    print("--- 3. Computing Streaming Pool ---")
    pool_h, pool_w = 14, 14
    final_out = np.zeros((pool_h, pool_w, OUT_CHANNELS), dtype=np.int8)

    for k in range(OUT_CHANNELS):
        for r in range(pool_h):
            for c in range(pool_w):
                # 在量化后的 8-bit 图上池化
                window = after_quant[r*2:r*2+2, c*2:c*2+2, k]
                final_out[r, c, k] = np.max(window)

    save_debug_tensor("4_final_after_pool", final_out)

    # 生成最终比对用的 txt
    with open("python_conv1_golden_out.txt", "w") as f:
        for r in range(pool_h):
            for c in range(pool_w):
                vals = [str(final_out[r, c, k]) for k in range(OUT_CHANNELS)]
                f.write("Valid Beat Output: " + " ".join(vals) + "\n")

    print("\n✅ All 5 stage-files generated in 'golden_model_debug_conv1/'.")

if __name__ == "__main__":
    run_simulation()
