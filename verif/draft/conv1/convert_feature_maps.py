import json
import os

def process_file(filepath):
    """读取文件，返回28个6x28矩阵的列表"""
    if not os.path.exists(filepath):
        print(f"文件 {filepath} 不存在，跳过")
        return None

    with open(filepath, 'r') as f:
        lines = [line.strip() for line in f if line.strip()]

    data = []
    for line in lines:
        parts = line.split()
        if len(parts) != 6:
            print(f"警告：{filepath} 中行 '{line}' 不是6个值，跳过")
            continue
        data.append(list(map(int, parts)))

    if len(data) != 784:
        print(f"警告：{filepath} 实际行数 {len(data)}，期望 784 行")

    # 分成28组（每组28行）
    groups = [data[i:i+28] for i in range(0, len(data), 28)]

    result = []
    for group in groups:
        # 初始化6个通道
        channels = [[] for _ in range(6)]
        for row in group:
            for ch in range(6):
                channels[ch].append(row[ch])
        result.append(channels)
    return result

def write_json_pretty(obj, filename):
    """将对象写入JSON文件，每个内部数组（通道）保持在一行内"""
    with open(filename, 'w') as f:
        f.write("[\n")
        for i, group in enumerate(obj):
            f.write("  [\n")
            for j, channel in enumerate(group):
                # 将通道数组转为紧凑的一行字符串
                line = "    " + json.dumps(channel, separators=(',', ':'))
                if j < len(group) - 1:
                    line += ","
                f.write(line + "\n")
            f.write("  ]")
            if i < len(obj) - 1:
                f.write(",")
            f.write("\n")
        f.write("]\n")

# 文件列表（可包含相对路径）
files = [
    "../../scripts/golden_model_debug_conv1/0_mac_only.txt",
    "../../scripts/golden_model_debug_conv1/1_after_bias.txt",
    "../../scripts/golden_model_debug_conv1/2_after_relu.txt",
    "../../scripts/golden_model_debug_conv1/3_after_quant_int8.txt"
]

# 如果文件不在当前目录，请修改为实际路径，例如：
# files = ["../../scripts/golden_model_debug_conv1/0_mac_only.txt", ...]

for fname in files:
    matrices = process_file(fname)
    if matrices is None:
        continue
    base = os.path.basename(fname)
    out_fname = f"converted_{base.replace('.txt', '.json')}"
    write_json_pretty(matrices, out_fname)
    print(f"已处理 {fname} -> {out_fname}")
