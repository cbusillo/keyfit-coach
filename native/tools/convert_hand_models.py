# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = [
#     "ai-edge-litert==2.4.1",
#     "coremltools==9.0",
#     "numpy==2.2.6",
#     "pillow==12.0.0",
#     "tflite==2.18.0",
#     "torch==2.7.0",
# ]
# ///
"""Converts MediaPipe's hand models to Core ML for the Neural Engine, and proves the result matches.

uv run native/tools/convert_hand_models.py [--task hand_landmarker.task] [--out native/Resources/Models]

Each TFLite graph is rebuilt op by op in PyTorch (NCHW), checked against the TFLite interpreter, traced, and
converted with coremltools to a float16 ML Program that takes the camera's pixel buffer (pixels / 255, RGB).
The Core ML result is then checked against the TFLite interpreter too. Nothing is downloaded unless --task is absent.
"""

from __future__ import annotations

import argparse
import hashlib
import math
import tempfile
import urllib.request
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import coremltools as ct
import numpy as np
import tflite
import torch
import torch.nn.functional as F
from ai_edge_litert.interpreter import Interpreter

TASK_URL = "https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task"
TASK_SHA256 = "fbc2a30080c3c557093b5ddfc334698132eb341044ccee322ccf8bcf3607cde1"
SAME_PADDING = tflite.Padding.SAME
OPERATOR_NAMES = {code: name for name, code in vars(tflite.BuiltinOperator).items() if not name.startswith("_")}
ACTIVATIONS = {
    tflite.ActivationFunctionType.NONE: lambda x: x,
    tflite.ActivationFunctionType.RELU: F.relu,
    tflite.ActivationFunctionType.RELU6: lambda x: torch.clamp(x, 0, 6),
}


@dataclass(frozen=True)
class ModelSpec:
    tflite_name: str
    coreml_name: str
    size: int
    output_names: tuple[str, ...]
    description: str


DETECTOR = ModelSpec(
    "hand_detector.tflite",
    "HandDetector",
    192,
    ("boxes", "scores"),
    "MediaPipe palm detector: 2016 SSD anchors, each with a box and 7 palm points (boxes), and a raw score (scores).",
)
LANDMARKS = ModelSpec(
    "hand_landmarks_detector.tflite",
    "HandLandmarks",
    224,
    ("landmarks", "presence", "handedness", "world"),
    "MediaPipe hand landmarks: 21 points in input pixels and depth (landmarks), hand presence and right-handedness"
    " probabilities, and 21 points in metres around the hand (world).",
)


def task_file(path: Path | None) -> Path:
    if path is not None:
        return path
    target = Path(tempfile.mkdtemp()) / "hand_landmarker.task"
    urllib.request.urlretrieve(TASK_URL, target)
    return target


def verified_models(task: Path) -> dict[str, bytes]:
    digest = hashlib.sha256(task.read_bytes()).hexdigest()
    if digest != TASK_SHA256:
        raise SystemExit(f"{task} has sha256 {digest}, not the pinned {TASK_SHA256}")
    with zipfile.ZipFile(task) as bundle:
        return {name: bundle.read(name) for name in (DETECTOR.tflite_name, LANDMARKS.tflite_name)}


class TfliteGraph(torch.nn.Module):
    """Runs one TFLite subgraph with PyTorch ops, holding 4-D tensors as NCHW."""

    def __init__(self, flatbuffer: bytes, input_scale: float = 1.0) -> None:
        super().__init__()
        self.input_scale = input_scale
        self.model = tflite.Model.GetRootAsModel(flatbuffer, 0)
        self.graph = self.model.Subgraphs(0)
        self.constants: dict[int, torch.Tensor] = {}
        self.steps: list[tuple[str, tflite.Operator]] = []
        for index in range(self.graph.OperatorsLength()):
            operator = self.graph.Operators(index)
            name = self._operator_name(operator)
            if name == "DEQUANTIZE":
                self.constants[operator.Outputs(0)] = self._constant(operator.Inputs(0)).float()
            else:
                self.steps.append((name, operator))

    def _operator_name(self, operator: tflite.Operator) -> str:
        code = self.model.OperatorCodes(operator.OpcodeIndex())
        return OPERATOR_NAMES[max(code.BuiltinCode(), code.DeprecatedBuiltinCode())]

    def _constant(self, tensor_index: int) -> torch.Tensor:
        if tensor_index in self.constants:
            return self.constants[tensor_index]
        tensor = self.graph.Tensors(tensor_index)
        raw = self.model.Buffers(tensor.Buffer()).DataAsNumpy()
        dtype = {tflite.TensorType.FLOAT16: np.float16, tflite.TensorType.FLOAT32: np.float32, tflite.TensorType.INT32: np.int32}[
            tensor.Type()
        ]
        values = np.frombuffer(raw.tobytes(), dtype=dtype).reshape(tensor.ShapeAsNumpy())
        return torch.from_numpy(values.copy())

    def _is_constant(self, tensor_index: int) -> bool:
        if tensor_index in self.constants:
            return True
        return self.model.Buffers(self.graph.Tensors(tensor_index).Buffer()).DataLength() > 0

    def _height_width(self, tensor_index: int) -> tuple[int, int]:
        shape = self.graph.Tensors(tensor_index).ShapeAsNumpy()
        return int(shape[1]), int(shape[2])

    def forward(self, image: torch.Tensor) -> tuple[torch.Tensor, ...]:
        values = {self.graph.Inputs(0): image}
        for name, operator in self.steps:
            inputs = [values[i] if i in values else self._constant(i) for i in operator.InputsAsNumpy() if i >= 0]
            values[operator.Outputs(0)] = getattr(self, f"_op_{name.lower()}")(operator, inputs)
        return tuple(values[self.graph.Outputs(i)] for i in range(self.graph.OutputsLength()))

    @staticmethod
    def _options(operator: tflite.Operator, kind: type) -> Any:
        options = kind()
        table = operator.BuiltinOptions()
        options.Init(table.Bytes, table.Pos)
        return options

    @staticmethod
    def _same_padding(
        x: torch.Tensor, height_width: tuple[int, int], kernel: tuple[int, int], stride: int, dilation: int = 1
    ) -> torch.Tensor:
        pads = []
        for size, k in zip(reversed(height_width), reversed(kernel), strict=True):
            total = max((math.ceil(size / stride) - 1) * stride + (k - 1) * dilation + 1 - size, 0)
            pads += [total // 2, total - total // 2]
        return F.pad(x, pads) if any(pads) else x

    def _convolve(
        self, operator: tflite.Operator, x: torch.Tensor, weight: torch.Tensor, bias: torch.Tensor, options: Any, groups: int
    ) -> torch.Tensor:
        kernel = (int(weight.shape[2]), int(weight.shape[3]))
        dilation = options.DilationHFactor()
        if options.Padding() == SAME_PADDING:
            x = self._same_padding(x, self._height_width(operator.Inputs(0)), kernel, options.StrideH(), dilation)
        out = F.conv2d(x, weight, bias, stride=options.StrideH(), dilation=dilation, groups=groups)
        return ACTIVATIONS[options.FusedActivationFunction()](out)

    def _op_conv_2d(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        x, weight, bias = inputs
        if operator.Inputs(0) == self.graph.Inputs(0):
            weight = weight * self.input_scale
        return self._convolve(operator, x, weight.permute(0, 3, 1, 2), bias, self._options(operator, tflite.Conv2DOptions), 1)

    def _op_depthwise_conv_2d(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        x, weight, bias = inputs
        options = self._options(operator, tflite.DepthwiseConv2DOptions)
        return self._convolve(operator, x, weight.permute(3, 0, 1, 2), bias, options, int(weight.shape[3]))

    def _op_prelu(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        x, alpha = inputs
        return torch.where(x >= 0, x, x * alpha.reshape(1, -1, 1, 1))

    def _op_add(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        options = self._options(operator, tflite.AddOptions)
        return ACTIVATIONS[options.FusedActivationFunction()](inputs[0] + inputs[1])

    def _op_max_pool_2d(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        options = self._options(operator, tflite.Pool2DOptions)
        kernel = (options.FilterHeight(), options.FilterWidth())
        x = inputs[0]
        if options.Padding() == SAME_PADDING:
            x = self._same_padding(x, self._height_width(operator.Inputs(0)), kernel, options.StrideH())
        return F.max_pool2d(x, kernel, options.StrideH())

    def _op_pad(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        x, paddings = inputs
        (_, _), (top, bottom), (left, right), (front, back) = paddings.tolist()
        return F.pad(x, [left, right, top, bottom, front, back])

    def _op_resize_bilinear(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        options = self._options(operator, tflite.ResizeBilinearOptions)
        if options.AlignCorners() or not options.HalfPixelCenters():
            raise NotImplementedError("only half-pixel bilinear resizing is rebuilt")
        return F.interpolate(inputs[0], size=tuple(inputs[1].tolist()), mode="bilinear", align_corners=False)

    def _op_reshape(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        x = inputs[0].permute(0, 2, 3, 1) if len(self.graph.Tensors(operator.Inputs(0)).ShapeAsNumpy()) == 4 else inputs[0]
        return x.reshape(tuple(self.graph.Tensors(operator.Outputs(0)).ShapeAsNumpy()))

    def _op_concatenation(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        return torch.cat(inputs, dim=self._options(operator, tflite.ConcatenationOptions).Axis())

    def _op_mean(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        if sorted(inputs[1].tolist()) != [1, 2]:
            raise NotImplementedError("only a mean over height and width is rebuilt")
        return inputs[0].mean(dim=(2, 3), keepdim=bool(self._options(operator, tflite.ReducerOptions).KeepDims()))

    def _op_fully_connected(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        options = self._options(operator, tflite.FullyConnectedOptions)
        x, weight, *bias = inputs
        return ACTIVATIONS[options.FusedActivationFunction()](F.linear(x.flatten(1), weight, bias[0] if bias else None))

    def _op_logistic(self, operator: tflite.Operator, inputs: list[torch.Tensor]) -> torch.Tensor:
        return torch.sigmoid(inputs[0])


def reference_outputs(flatbuffer: bytes, image: np.ndarray) -> list[np.ndarray]:
    interpreter = Interpreter(model_content=flatbuffer)
    interpreter.allocate_tensors()
    interpreter.set_tensor(interpreter.get_input_details()[0]["index"], image)
    interpreter.invoke()
    return [interpreter.get_tensor(detail["index"]) for detail in interpreter.get_output_details()]


def test_images(size: int) -> list[np.ndarray]:
    generator = np.random.default_rng(0)
    gradient = np.linspace(0, 1, size, dtype=np.float32)
    shapes = [
        generator.random((1, size, size, 3), dtype=np.float32),
        np.broadcast_to(gradient[None, :, None, None] * gradient[None, None, :, None], (1, size, size, 3)).copy(),
        np.full((1, size, size, 3), 0.5, np.float32),
    ]
    return [image.astype(np.float32) for image in shapes]


def largest_difference(left: list[np.ndarray], right: list[np.ndarray]) -> float:
    return max(float(np.max(np.abs(a.reshape(-1) - b.reshape(-1)))) for a, b in zip(left, right, strict=True))


def check_rebuild(graph: TfliteGraph, flatbuffer: bytes, size: int) -> float:
    worst = 0.0
    for image in test_images(size):
        with torch.no_grad():
            rebuilt = [t.numpy() for t in graph(torch.from_numpy(image).permute(0, 3, 1, 2))]
        worst = max(worst, largest_difference(rebuilt, reference_outputs(flatbuffer, image)))
    return worst


def convert(flatbuffer: bytes, spec: ModelSpec) -> ct.models.MLModel:
    """Takes 0-255 pixels: the models' 1/255 input scale is folded into the first convolution, so no scaling step
    is left outside the Neural Engine."""
    example = torch.zeros(1, 3, spec.size, spec.size)
    traced = torch.jit.trace(TfliteGraph(flatbuffer, input_scale=1 / 255).eval(), example)
    model = ct.convert(
        traced,
        inputs=[ct.ImageType(name="image", shape=example.shape, color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name=name) for name in spec.output_names],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS18,
    )
    model.short_description = spec.description
    model.license = "Apache 2.0: converted from MediaPipe's hand_landmarker.task (Google)."
    return model


def check_coreml(model: ct.models.MLModel, flatbuffer: bytes, spec: ModelSpec) -> dict[str, tuple[float, float]]:
    """Per output: the largest difference from TFLite, and the largest TFLite value it is measured against."""
    from PIL import Image

    worst = {name: (0.0, 0.0) for name in spec.output_names}
    for image in test_images(spec.size):
        pixels = np.round(image[0] * 255).astype(np.uint8)
        predicted = model.predict({"image": Image.fromarray(pixels)})
        reference = reference_outputs(flatbuffer, pixels[None].astype(np.float32) / 255)
        for name, expected in zip(spec.output_names, reference, strict=True):
            difference = largest_difference([predicted[name]], [expected])
            magnitude = float(np.max(np.abs(expected)))
            worst[name] = (max(worst[name][0], difference), max(worst[name][1], magnitude))
    return worst


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--task", type=Path)
    parser.add_argument("--out", type=Path, default=Path(__file__).resolve().parents[1] / "Resources" / "Models")
    arguments = parser.parse_args()
    models = verified_models(task_file(arguments.task))
    for spec in (DETECTOR, LANDMARKS):
        flatbuffer = models[spec.tflite_name]
        graph = TfliteGraph(flatbuffer)
        print(f"{spec.coreml_name}: rebuilt graph differs from TFLite by at most {check_rebuild(graph, flatbuffer, spec.size):.2e}")
        model = convert(flatbuffer, spec)
        for name, (difference, magnitude) in check_coreml(model, flatbuffer, spec).items():
            print(
                f"{spec.coreml_name}.{name}: Core ML differs from TFLite by at most {difference:.3g} (values up to {magnitude:.3g})"
            )
        model.save(arguments.out / f"{spec.coreml_name}.mlpackage")


if __name__ == "__main__":
    main()
