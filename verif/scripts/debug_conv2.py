import numpy as np
import os

# ================= 配置区域 (请与 RTL 参数保持一致) =================
QUANT_SHIFT = 8      # 右移 8 位
INPUT_H, INPUT_W = 14, 14  # Pool1 的输出作为 Conv2 的输入
IN_CHANNELS = 6      # Conv1 的输出通道
OUT_CHANNELS = 16    # Conv2 的输出通道 (对应 16x16 阵列高度)
KERNEL_SIZE = 5
PADDING = 0          # LeNet Conv2 通常不补边: (14-5+1)=10

# 文件路径
RTL_DIR = "../../hardware/rtl/init_files/conv2"
WEIGHTS_FILE = os.path.join(RTL_DIR, "conv2_weights.hex")
BIAS_FILE    = os.path.join(RTL_DIR, "conv2_bias.hex")
IFMAP_FILE   = os.path.join(RTL_DIR, "conv2_ifmap.hex")
OUTPUT_DIR   = "golden_model_debug_conv2"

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
    print("--- 1. Loading Conv2 Data ---")

    # 1. 加载输入特征图 (14x14x6, 48-bit per pixel)
    ifmap_raw = np.zeros((INPUT_H, INPUT_W, IN_CHANNELS), dtype=np.int32)
    with open(IFMAP_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for idx, line in enumerate(lines):
            r, c = idx // INPUT_W, idx % INPUT_W
            val = int(line, 16)
            for ic in range(IN_CHANNELS):
                byte = (val >> (ic * 8)) & 0xFF
                ifmap_raw[r, c, ic] = hex2signed(byte, 8)

    # 2. 加载权重 (150行, 128-bit per line: OC15...OC0)
    weights = np.zeros((OUT_CHANNELS, IN_CHANNELS, KERNEL_SIZE, KERNEL_SIZE), dtype=np.int32)
    with open(WEIGHTS_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for idx, line in enumerate(lines):
            ic = idx // (KERNEL_SIZE * KERNEL_SIZE)
            rem = idx % (KERNEL_SIZE * KERNEL_SIZE)
            kh = rem // KERNEL_SIZE
            kw = rem % KERNEL_SIZE

            val = int(line, 16)
            for oc in range(OUT_CHANNELS):
                byte = (val >> (oc * 8)) & 0xFF
                weights[oc, ic, kh, kw] = hex2signed(byte, 8)

    # 3. 加载偏置 (16行, 32-bit signed)
    bias = []
    with open(BIAS_FILE, 'r') as f:
        for line in f:
            if line.strip():
                bias.append(hex2signed(int(line.strip(), 16), 32))
    bias = np.array(bias, dtype=np.int32)

    return ifmap_raw, weights, bias

def save_debug_tensor(name, tensor):
    """保存 Tensor: 每一行代表一个像素位置的所有 16 个通道值"""
    filepath = os.path.join(OUTPUT_DIR, f"{name}.txt")
    h, w, c = tensor.shape
    with open(filepath, "w") as f:
        f.write(f"# Shape: {h}x{w}x{c}\n")
        for r in range(h):
            for col in range(w):
                # 格式化输出，方便阅读
                line = " ".join([f"{tensor[r, col, k]:6d}" for k in range(c)])
                f.write(line + "\n")
    print(f"   -> Saved {name}.txt")

def run_simulation():
    ifmap, weights, bias = load_data()

    # 输出尺寸 10x10
    out_h, out_w = 10, 10

    mac_only    = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_bias  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_relu  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_quant = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int8)

    print("--- 2. Computing Conv2 Stages (3D Convolution) ---")
    for oc in range(OUT_CHANNELS):
        b = bias[oc]
        for r in range(out_h):
            for c in range(out_w):
                # 提取 5x5x6 窗口
                window = ifmap[r:r+KERNEL_SIZE, c:c+KERNEL_SIZE, :]
                # 提取权重并对齐通道
                kernel = weights[oc].transpose(1, 2, 0)

                # --- [Stage 0: 3D MAC] ---
                mac_val = np.sum(window * kernel)
                mac_only[r, c, oc] = mac_val

                # --- [Stage 1: Add Bias] ---
                val_b = mac_val + b
                after_bias[r, c, oc] = val_b

                # --- [Stage 2: ReLU] ---
                val_relu = max(0, val_b)
                after_relu[r, c, oc] = val_relu

                # --- [Stage 3: Quantization] ---
                val_shifted = val_relu >> QUANT_SHIFT
                after_quant[r, c, oc] = saturate_int8(val_shifted)

    # 保存所有中间结果用于 Debug
    save_debug_tensor("0_mac_only", mac_only)
    save_debug_tensor("1_after_bias", after_bias)
    save_debug_tensor("2_after_relu", after_relu)      # ✅ 现在添加了 ReLU 输出
    save_debug_tensor("3_after_quant_int8", after_quant)

    # --- [Stage 4: Max Pooling] ---
    print("--- 3. Computing Pool2 ---")
    pool_h, pool_w = 5, 5
    final_out = np.zeros((pool_h, pool_w, OUT_CHANNELS), dtype=np.int8)

    for k in range(OUT_CHANNELS):
        for r in range(pool_h):
            for c in range(pool_w):
                window = after_quant[r*2:r*2+2, c*2:c*2+2, k]
                final_out[r, c, k] = np.max(window)

    save_debug_tensor("4_final_after_pool", final_out)

    # 生成 Verilog 比对文本
    with open("python_conv2_golden_out.txt", "w") as f:
        for r in range(pool_h):
            for c in range(pool_w):
                vals = [str(final_out[r, c, k]) for k in range(OUT_CHANNELS)]
                f.write("Valid Beat Output: " + " ".join(vals) + "\n")

    print("\n✅ All 5 stage-files generated in 'golden_model_debug_conv2/'.")

if __name__ == "__main__":
    run_simulation()
