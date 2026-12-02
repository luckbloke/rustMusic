"""生成一个最小的「文本→波形」ONNX 模型，用于验证 ONNX 歌声链路。

它不是真的歌声模型，只是一个**形状与接口都合法**的替身：
输入 `x`(音素 id)、`x_lengths`、`midi`，输出 1 秒 440 Hz 正弦，
幅度由音素 id 的均值决定。这样可以在没有几百 MB 权重的前提下，
验证「拼音 → 音素 id → 张量 → ORT 推理 → 波形 → 重采样/对齐/混音」整条链路。

用法：python native/testdata/make_tiny_model.py
产物：native/testdata/tiny_sing.onnx 与 native/testdata/pack/model.json
"""

import hashlib
import json
import os

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper

HERE = os.path.dirname(os.path.abspath(__file__))
SR = 44100
DURATION = 1.0
N = int(SR * DURATION)

# 常量张量
const_amp = numpy_helper.from_array(np.array([100.0], dtype=np.float32), name="divisor")
const_two_pi = numpy_helper.from_array(np.array([2.0 * np.pi * 440.0 / SR], dtype=np.float32), name="phase_k")
const_zero = numpy_helper.from_array(np.array(0, dtype=np.int64), name="zero")
const_one = numpy_helper.from_array(np.array(1, dtype=np.int64), name="one")
const_n = numpy_helper.from_array(np.array(N, dtype=np.int64), name="n_samples")
shape_out = numpy_helper.from_array(np.array([1, 1, N], dtype=np.int64), name="out_shape")

nodes = [
    # amp = mean(x) / 100
    helper.make_node("Cast", ["x"], ["xf"], to=TensorProto.FLOAT, name="cast_x"),
    helper.make_node("ReduceMean", ["xf"], ["xmean"], axes=[1], keepdims=1, name="mean"),
    helper.make_node("Div", ["xmean", "divisor"], ["amp"], name="amp"),
    # tone = sin(2π*440*t)
    helper.make_node("Range", ["zero", "n_samples", "one"], ["idx"], name="range"),
    helper.make_node("Cast", ["idx"], ["idxf"], to=TensorProto.FLOAT, name="cast_idx"),
    helper.make_node("Mul", ["idxf", "phase_k"], ["phase"], name="phase"),
    helper.make_node("Sin", ["phase"], ["tone"], name="sine"),
    helper.make_node("Reshape", ["tone", "out_shape"], ["tone3"], name="reshape"),
    helper.make_node("Mul", ["tone3", "amp"], ["audio"], name="apply_amp"),
]

graph = helper.make_graph(
    nodes,
    "tiny_sing",
    inputs=[
        helper.make_tensor_value_info("x", TensorProto.INT64, ["batch", "phonemes"]),
        helper.make_tensor_value_info("x_lengths", TensorProto.INT64, [1]),
        helper.make_tensor_value_info("midi", TensorProto.INT64, ["batch", "phonemes"]),
    ],
    outputs=[helper.make_tensor_value_info("audio", TensorProto.FLOAT, [1, 1, N])],
    initializer=[const_amp, const_two_pi, const_zero, const_one, const_n, shape_out],
)

model = helper.make_model(
    graph,
    opset_imports=[helper.make_opsetid("", 17)],
    producer_name="shenglan-tiny-sing",
)
model.ir_version = 9
onnx.checker.check_model(model)

out_model = os.path.join(HERE, "tiny_sing.onnx")
onnx.save(model, out_model)

with open(out_model, "rb") as f:
    digest = hashlib.sha256(f.read()).hexdigest()

pack_dir = os.path.join(HERE, "pack")
os.makedirs(pack_dir, exist_ok=True)
spec = {
    "name": "测试正弦歌声",
    "description": "仅用于验证 ONNX 链路的最小模型（1 秒 440Hz，幅度随音素 id 变化）",
    "license": "MIT",
    "license_url": "https://opensource.org/licenses/MIT",
    "attribution": "声澜音乐自检用模型",
    "formant_scale": 1.0,
    "brightness": 1.0,
    "onnx": {
        "model_file": "model.onnx",
        "sample_rate": SR,
        "weights_sha256": digest,
        "license": "MIT",
        "allow_commercial": True,
        "inputs": [
            {"name": "x", "kind": "phoneme_ids"},
            {"name": "x_lengths", "kind": "length"},
            {"name": "midi", "kind": "midi"},
        ],
        "output": "audio",
    },
}
with open(os.path.join(pack_dir, "model.json"), "w", encoding="utf-8") as f:
    json.dump(spec, f, ensure_ascii=False, indent=2)

# 顺手把权重复制成音色包要求的文件名
with open(out_model, "rb") as src, open(os.path.join(pack_dir, "model.onnx"), "wb") as dst:
    dst.write(src.read())

print("model bytes:", os.path.getsize(out_model))
print("sha256:", digest)
print("pack:", pack_dir)
