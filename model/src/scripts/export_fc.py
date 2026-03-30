'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Array)
 @Date: 2026-03-30
 @Description: 1. Load and Flatten Conv2 output (Pool2).
               2. Export FC1/2/3 weights (128-bit) and bias (32-bit).
               3. Run FC Golden Model simulation with PPU quantization (Shift 8).
               4. Target Dir: ../../../hardware/rtl/init_files/fc
'''
import torch
import torch.nn as nn
import numpy as np
import os

# 配置
SCALE_W = 128.0
SCALE_B = 128.0 * 128.0
QUANT_SHIFT = 8 # FC 层间量化右移位数

# 路径配置
CONV2_DIR = "../../../hardware/rtl/init_files/conv2"
FC_DIR    = "../../../hardware/rtl/init_files/fc"
CONV2_OFMAP_FILE = os.path.join(CONV2_DIR, "conv2_ofmap.hex")

if not os.path.exists(FC_DIR):
    os.makedirs(FC_DIR)

class LeNet5(nn.Module):
    def __init__(self):
        super().__init__()
        self.features = nn.Sequential(
            nn.Conv2d(1, 6, kernel_size=5, padding=2),
            nn.ReLU(),
            nn.MaxPool2d(kernel_size=2, stride=2),
            nn.Conv2d(6, 16, kernel_size=5),
            nn.ReLU(),
            nn.MaxPool2d(kernel_size=2, stride=2)
        )
        self.classifier = nn.Sequential(
            nn.Flatten(),
            nn.Linear(16*5*5, 120),
            nn.ReLU(inplace=True),
            nn.Linear(120, 84),
            nn.ReLU(inplace=True),
            nn.Linear(84, 10)
        )

# ================= 辅助函数 =================
def hex2signed(val, bits=8):
    if val & (1 << (bits - 1)): val -= (1 << bits)
    return val

def to_hex(val, width):
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    return max(min(int(val), 127), -128)

# ================= 数据转换逻辑 =================
def load_and_flatten_conv2():
    print("--- 1. Parsing Conv2 OFMap (Pool2) & Flattening ---")
    # conv2_ofmap.hex 有 25 行，每行 16 个通道
    # 建立 [16, 5, 5] 矩阵以便匹配 PyTorch Flatten 顺序
    pool2_tensor = np.zeros((16, 5, 5), dtype=np.int32)

    with open(CONV2_OFMAP_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for idx, line in enumerate(lines):
            r, c = idx // 5, idx % 5
            val = int(line, 16)
            for ch in range(16):
                byte = (val >> (ch * 8)) & 0xFF
                pool2_tensor[ch, r, c] = hex2signed(byte, 8)

    # PyTorch Flatten: 按 (C, H, W) 展平
    flattened = pool2_tensor.flatten() # 长度 400

    # 导出 fc1_ifmap.hex (供硬件测试激励使用)
    # 格式：每行一个字节 (Int8 Hex)
    with open(os.path.join(FC_DIR, "fc1_ifmap.hex"), 'w') as f:
        for val in flattened:
            f.write(to_hex(val, 8) + "\n")

    print(f"   -> fc1_ifmap.hex generated (400 elements).")
    return flattened

def export_fc_and_sim(name, weight, bias, input_data, output_dir, has_relu=True):
    """
    导出 FC 权重/偏置，并计算 Golden 输出
    weight: [Out_Feat, In_Feat]
    """
    out_feat, in_feat = weight.shape
    num_groups = (out_feat + 15) // 16
    total_out_padded = num_groups * 16

    print(f"--- Processing {name.upper()} ({out_feat}x{in_feat}) ---")

    # 1. 导出硬件权重 (128-bit packed)
    weight_hex = []
    np_w = np.zeros((total_out_padded, in_feat), dtype=np.int32)
    for g in range(num_groups):
        for i in range(in_feat):
            line_val = 0
            for k in range(16):
                oc = g * 16 + k
                if oc < out_feat:
                    val_f = weight[oc, i].item()
                    val_i = max(min(int(round(val_f * SCALE_W)), 127), -128)
                    np_w[oc, i] = val_i
                    line_val |= ((val_i & 0xFF) << (k * 8))
            weight_hex.append(f"{line_val:032x}")
    with open(os.path.join(output_dir, f"{name}_weights.hex"), 'w') as f:
        f.write("\n".join(weight_hex))

    # 2. 导出硬件偏置 (32-bit)
    bias_hex = []
    np_b = np.zeros(total_out_padded, dtype=np.int32)
    for i in range(total_out_padded):
        if i < out_feat:
            val_i = int(round(bias[i].item() * SCALE_B))
            np_b[i] = val_i
            bias_hex.append(to_hex(val_i, 32))
        else:
            bias_hex.append("00000000")
    with open(os.path.join(output_dir, f"{name}_bias.hex"), 'w') as f:
        f.write("\n".join(bias_hex))

    # 3. Golden Model 仿真 (Linear -> PPU)
    # result = W * x + b
    res = np.dot(np_w[:out_feat, :], input_data) + np_b[:out_feat]
    if has_relu:
        res = np.maximum(0, res)

    # PPU 量化: 右移 8 位并饱和到 int8
    res_quant = np.array([saturate_int8(v >> QUANT_SHIFT) for v in res], dtype=np.int8)

    # 导出仿真结果 (fcX_ofmap.hex)
    with open(os.path.join(output_dir, f"{name}_ofmap.hex"), 'w') as f:
        for v in res_quant:
            f.write(to_hex(v, 8) + "\n")

    print(f"   -> {name}_weights.hex, {name}_bias.hex, {name}_ofmap.hex generated.")
    return res_quant

# ================= 主流程 =================
def main():
    # 加载模型
    device = torch.device('cpu')
    model = LeNet5()
    weights_path = "../LeNet/lenet_weights.pth"
    if os.path.exists(weights_path):
        model.load_state_dict(torch.load(weights_path, map_location=device))
        print(f"Loaded weights from {weights_path}")
    else:
        print("Warning: weights not found, using random.")

    # 1. 获取输入特征
    fc1_in = load_and_flatten_conv2()

    # 2. FC1 (120x400)
    fc1_out = export_fc_and_sim("fc1", model.classifier[1].weight.data,
                                model.classifier[1].bias.data, fc1_in, FC_DIR)

    # 3. FC2 (84x120)
    fc2_out = export_fc_and_sim("fc2", model.classifier[3].weight.data,
                                model.classifier[3].bias.data, fc1_out, FC_DIR)

    # 4. FC3 (10x84) - 通常最后一层没有 ReLU
    fc3_out = export_fc_and_sim("fc3", model.classifier[5].weight.data,
                                model.classifier[5].bias.data, fc2_out, FC_DIR, has_relu=False)

    # 特别导出最终预测结果 (FC3 最大的那个就是预测数字)
    print(f"\nFinal Prediction: {np.argmax(fc3_out)}")
    print(f"FC3 raw values: {fc3_out}")

if __name__ == "__main__":
    main()
