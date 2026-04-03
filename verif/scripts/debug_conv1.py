import numpy as np
import os

# ================= 配置区域 =================
QUANT_SHIFT = 8
INPUT_H, INPUT_W = 28, 28
PADDING = 2
KERNEL_SIZE = 5
OUT_CHANNELS = 6

RTL_DIR = "../../hardware/rtl/init_files/conv1"
WEIGHTS_FILE = os.path.join(RTL_DIR, "conv1_weights.hex")
BIAS_FILE    = os.path.join(RTL_DIR, "conv1_bias.hex")
IMAGE_FILE   = os.path.join(RTL_DIR, "input_image.hex")
OUTPUT_DIR   = "golden_model_debug_conv1"

if not os.path.exists(OUTPUT_DIR):
    os.makedirs(OUTPUT_DIR)

# ================= 工具函数 =================
def hex2signed(val, bits):
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def saturate_int8(val):
    if val > 127: return 127
    elif val < -128: return -128
    else: return int(val)

def save_debug_tensor(name, tensor):
    filepath = os.path.join(OUTPUT_DIR, f"{name}.txt")
    h, w, c = tensor.shape
    with open(filepath, "w") as f:
        f.write(f"# Shape: {h}x{w}x{c}\n")
        for r in range(h):
            for col in range(w):
                line = " ".join([str(tensor[r, col, k]) for k in range(c)])
                f.write(line + "\n")

# ================= 数据加载 =================
def load_data():
    print("loading data")

    # --- input：改为 signed ---
    img_raw = []
    with open(IMAGE_FILE, 'r') as f:
        for line in f:
            if line.strip():
                img_raw.append(hex2signed(int(line.strip(), 16), 8))
    img = np.array(img_raw, dtype=np.int32).reshape(INPUT_H, INPUT_W)

    # --- weight：保持 signed ---
    w_raw = [[] for _ in range(OUT_CHANNELS)]
    with open(WEIGHTS_FILE, 'r') as f:
        for line in f:
            if line.strip():
                val = int(line.strip(), 16)
                for k in range(OUT_CHANNELS):
                    byte = (val >> (k * 8)) & 0xFF
                    w_raw[k].append(hex2signed(byte, 8))
    weights = np.array(w_raw).reshape(OUT_CHANNELS, KERNEL_SIZE, KERNEL_SIZE)

    # --- bias：signed 32 ---
    bias = []
    with open(BIAS_FILE, 'r') as f:
        for line in f:
            if line.strip():
                bias.append(hex2signed(int(line.strip(), 16), 32))
    bias = np.array(bias[:OUT_CHANNELS], dtype=np.int32)

    return img, weights, bias

# ================= 主计算 =================
def run_simulation():
    img, weights, bias = load_data()

    padded_img = np.pad(img, ((PADDING, PADDING), (PADDING, PADDING)), 'constant', constant_values=0)

    out_h, out_w = 28, 28

    mac_only    = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_bias  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_relu  = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int32)
    after_quant = np.zeros((out_h, out_w, OUT_CHANNELS), dtype=np.int8)

    print("computing")

    for k in range(OUT_CHANNELS):
        kernel = weights[k]
        b = bias[k]

        for r in range(out_h):
            for c in range(out_w):

                window = padded_img[r:r+KERNEL_SIZE, c:c+KERNEL_SIZE]

                # signed × signed
                mac_val = int(np.sum(window * kernel))
                mac_only[r, c, k] = mac_val

                val_b = mac_val + b
                after_bias[r, c, k] = val_b

                val_relu = max(0, val_b)
                after_relu[r, c, k] = val_relu

                val_shifted = val_relu >> QUANT_SHIFT
                val_q = saturate_int8(val_shifted)
                after_quant[r, c, k] = val_q

    save_debug_tensor("0_mac_only", mac_only)
    save_debug_tensor("1_after_bias", after_bias)
    save_debug_tensor("2_after_relu", after_relu)
    save_debug_tensor("3_after_quant_int8", after_quant)

    print("pooling")

    pool_h, pool_w = 14, 14
    final_out = np.zeros((pool_h, pool_w, OUT_CHANNELS), dtype=np.int8)

    for k in range(OUT_CHANNELS):
        for r in range(pool_h):
            for c in range(pool_w):
                window = after_quant[r*2:r*2+2, c*2:c*2+2, k]
                final_out[r, c, k] = np.max(window)

    save_debug_tensor("4_final_after_pool", final_out)

    with open("python_conv1_golden_out.txt", "w") as f:
        for r in range(pool_h):
            for c in range(pool_w):
                vals = [str(final_out[r, c, k]) for k in range(OUT_CHANNELS)]
                f.write("Valid Beat Output: " + " ".join(vals) + "\n")

    print("done")

# ================= 入口 =================
if __name__ == "__main__":
    run_simulation()
