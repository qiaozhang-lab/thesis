'''
 @Author: Qiao Zhang (Updated for 16x16 Systolic Array)
 @Date: 2026-04-02
 @Description: 1. 加载并展平 Conv2 输出 (Pool2)。
               2. 导出 FC1/2/3 权重 (128-bit packed) 与 偏置 (32-bit)。
               3. 运行 FC Golden Model 仿真 (对齐 PPU 逻辑)。
'''
import torch
import torch.nn as nn
import numpy as np
import os
import sys

# ==================== 1. 配置区域 ====================
SCALE_W = 128.0
SCALE_B = 128.0 * 128.0
QUANT_SHIFT = 8

# 路径配置
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODEL_DIR = os.path.join(BASE_DIR, "../LeNet")
sys.path.append(MODEL_DIR)

CONV2_DIR = "../../../hardware/rtl/init_files/conv2"
FC_DIR    = "../../../hardware/rtl/init_files/fc"
CONV2_OFMAP_FILE = os.path.join(CONV2_DIR, "conv2_ofmap.hex")

if not os.path.exists(FC_DIR):
    os.makedirs(FC_DIR)

# ==================== 2. 辅助函数 ====================
def hex2signed(val, bits=8):
    if val & (1 << (bits - 1)):
        val -= (1 << bits)
    return val

def to_hex(val, width):
    mask = (1 << width) - 1
    return f"{(int(val) & mask):0{width//4}x}"

def saturate_int8(val):
    return max(min(int(val), 127), -128)

# ==================== 3. 数据处理逻辑 ====================
def load_and_flatten_conv2():
    print("--- 1. Parsing Conv2 OFMap (Pool2) & Flattening ---")
    # conv2_ofmap.hex 有 25 行，每行 16 个通道
    # 建立 [16, 5, 5] 矩阵以便匹配 PyTorch Flatten 顺序 (C, H, W)
    pool2_tensor = np.zeros((16, 5, 5), dtype=np.int32)

    if not os.path.exists(CONV2_OFMAP_FILE):
        raise FileNotFoundError(f"Missing input file: {CONV2_OFMAP_FILE}")

    with open(CONV2_OFMAP_FILE, 'r') as f:
        lines = [l.strip() for l in f if l.strip()]
        for idx, line in enumerate(lines):
            r, c = idx // 5, idx % 5
            val = int(line, 16)
            for ch in range(16):
                # 提取 8-bit 并转为有符号数
                byte = (val >> (ch * 8)) & 0xFF
                pool2_tensor[ch, r, c] = hex2signed(byte, 8)

    # PyTorch 默认 Flatten 顺序为 (C, H, W) -> [400]
    flattened = pool2_tensor.flatten()

    # 导出硬件测试激励
    with open(os.path.join(FC_DIR, "fc1_ifmap.hex"), 'w') as f:
        for val in flattened:
            f.write(to_hex(val, 8) + "\n")

    print(f"   -> fc1_ifmap.hex generated ({len(flattened)} elements).")
    return flattened

def export_fc_and_sim(name, weight, bias, input_data, output_dir, has_relu=True):
    """
    导出 FC 权重/偏置，并计算 Golden 输出
    """
    out_feat, in_feat = weight.shape
    # 硬件每拍处理 16 个 OC (Output Channels)
    num_groups = (out_feat + 15) // 16
    total_out_padded = num_groups * 16

    print(f"--- Processing {name.upper()} ({out_feat}x{in_feat}) ---")

    # 1. 导出硬件权重 (128-bit packed: OC15...OC0)
    weight_hex = []
    np_w = np.zeros((total_out_padded, in_feat), dtype=np.int32)
    for g in range(num_groups):
        for i in range(in_feat):
            line_val = 0
            for k in range(16):
                oc = g * 16 + k
                if oc < out_feat:
                    val_f = weight[oc, i].item()
                    val_i = to_fixed_val = max(min(int(round(val_f * SCALE_W)), 127), -128)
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

    # 3. Golden Model 仿真 (Matrix-Vector Multiply)
    # 硬件计算时，input_data 已经是 signed int8
    res = np.dot(np_w[:out_feat, :], input_data) + np_b[:out_feat]

    # 对齐 PPU 逻辑: ReLU -> Shift -> Saturate
    if has_relu:
        res = np.maximum(0, res)

    # 量化与饱和
    res_quant = np.array([saturate_int8(v >> QUANT_SHIFT) for v in res], dtype=np.int8)

    # 导出结果
    with open(os.path.join(output_dir, f"{name}_ofmap.hex"), 'w') as f:
        for v in res_quant:
            f.write(to_hex(v, 8) + "\n")

    print(f"   -> {name}_weights, bias, ofmap files generated.")
    return res_quant

# ==================== 4. 主流程 ====================
def main():
    # 1. 加载模型
    from LeNet5 import LeNet5
    device = torch.device('cpu')
    model = LeNet5()

    weights_path = os.path.join(MODEL_DIR, "lenet_weights.pth")
    if os.path.exists(weights_path):
        # 增加 weights_only=True 消除安全警告
        model.load_state_dict(torch.load(weights_path, map_location=device, weights_only=True))
        print(f"Loaded weights from {weights_path}")
    else:
        print("Warning: weights not found, using random.")

    model.eval()

    # 2. 获取输入特征 (Flattened Pool2)
    fc1_in = load_and_flatten_conv2()

    # 3. FC1 (120x400) - classifier[1] 是 Linear 层
    fc1_out = export_fc_and_sim("fc1", model.classifier[1].weight.data,
                                model.classifier[1].bias.data, fc1_in, FC_DIR)

    # 4. FC2 (84x120) - classifier[3] 是 Linear 层
    fc2_out = export_fc_and_sim("fc2", model.classifier[3].weight.data,
                                model.classifier[3].bias.data, fc1_out, FC_DIR)

    # 5. FC3 (10x84) - classifier[5] 是 Linear 层 (无 ReLU)
    fc3_out = export_fc_and_sim("fc3", model.classifier[5].weight.data,
                                model.classifier[5].bias.data, fc2_out, FC_DIR, has_relu=False)

    # 最终预测结果验证
    prediction = np.argmax(fc3_out)
    print(f"\n✅ All process completed.")
    print(f"Final Prediction: {prediction}")
    print(f"FC3 output values: {fc3_out}")

if __name__ == "__main__":
    main()
