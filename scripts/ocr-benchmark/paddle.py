"""Run fixed PP-OCR model pairs against the Swift benchmark's PNG fixtures."""
import argparse
import json
import math
from pathlib import Path
from time import perf_counter

import cv2
import numpy as np
import pyclipper
import yaml


def model_config(directory):
    return yaml.safe_load((directory / "inference.yml").read_text())


class Paddle:
    def __init__(self, version, assets, compiled_v5=None, v6_detection="small", v6_recognition="small"):
        self.fixed = version == "v5"
        if self.fixed:
            import coremltools as ct

            names = ("pp_ocrv5_det_960", "pp_ocrv5_rec_48x320")
            directory = compiled_v5 or assets / "artefacts"
            extension = "mlmodelc" if compiled_v5 else "mlpackage"
            load = ct.models.CompiledMLModel if compiled_v5 else ct.models.MLModel
            models = [
                load(str(directory / f"{name}.{extension}"), compute_units=ct.ComputeUnit.CPU_AND_NE)
                for name in names
            ]

            def coreml(index, image):
                feature = ("probmap", "logits")[index]
                return models[index].predict({"image": image})[feature]

            self.predict = coreml
            self.threshold, self.box_threshold, self.expansion = 0.3, 0.6, 1.5
            dictionary = model_config(assets / "PP-OCRv5_mobile_rec")
        else:
            import onnxruntime as ort

            directories = [
                assets / f"PP-OCRv6_{v6_detection}_det_onnx",
                assets / f"PP-OCRv6_{v6_recognition}_rec_onnx",
            ]
            options = ort.SessionOptions()
            options.intra_op_num_threads = 4
            options.inter_op_num_threads = 1
            sessions = [
                ort.InferenceSession(str(directory / "inference.onnx"), sess_options=options,
                                     providers=["CPUExecutionProvider"])
                for directory in directories
            ]
            assert all(session.get_providers() == ["CPUExecutionProvider"] for session in sessions)

            def onnx(index, image):
                return sessions[index].run(None, {sessions[index].get_inputs()[0].name: image})[0]

            self.predict = onnx
            config = model_config(directories[0])["PostProcess"]
            self.threshold, self.box_threshold, self.expansion = (
                config["thresh"], config["box_thresh"], config["unclip_ratio"],
            )
            dictionary = model_config(directories[1])
        self.characters = [""] + dictionary["PostProcess"]["character_dict"] + [" "]

    def detect(self, image):
        height, width = image.shape[:2]
        scale = 960 / max(width, height)
        if self.fixed:
            new_width = max(1, round(width * scale))
            new_height = max(1, round(height * scale))
        else:
            scale = min(1, scale)
            new_width = max(32, round(width * scale / 32) * 32)
            new_height = max(32, round(height * scale / 32) * 32)
        resized = cv2.resize(image, (new_width, new_height))
        if self.fixed:
            resized = cv2.copyMakeBorder(resized, 0, 960 - new_height, 0, 960 - new_width,
                                         cv2.BORDER_CONSTANT, value=(0, 0, 0))
        pixels = resized.astype(np.float32) / np.float32(255)
        pixels -= np.array([0.485, 0.456, 0.406], dtype=np.float32)
        pixels /= np.array([0.229, 0.224, 0.225], dtype=np.float32)
        probabilities = self.predict(0, np.ascontiguousarray(pixels.transpose(2, 0, 1)[None]))[0, 0]
        probabilities = probabilities[:new_height, :new_width]
        contours, _ = cv2.findContours((probabilities > self.threshold).astype(np.uint8),
                                       cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
        boxes = []
        for contour in contours[:1000]:
            rectangle = cv2.minAreaRect(contour)
            if min(rectangle[1]) < 3:
                continue
            box = cv2.boxPoints(rectangle)
            x, y, w, h = cv2.boundingRect(box)
            x, y = max(0, x), max(0, y)
            crop = probabilities[y:y + h, x:x + w]
            mask = np.zeros(crop.shape, dtype=np.uint8)
            cv2.fillPoly(mask, [(box - (x, y)).astype(np.int32)], 1)
            if cv2.mean(crop, mask=mask)[0] < self.box_threshold:
                continue
            integer_box = (box * 16).round().astype(np.int32)
            distance = cv2.contourArea(box) * self.expansion / cv2.arcLength(box, True)
            offset = pyclipper.PyclipperOffset()
            offset.AddPath(integer_box.tolist(), pyclipper.JT_ROUND, pyclipper.ET_CLOSEDPOLYGON)
            expanded = offset.Execute(distance * 16)
            if len(expanded) != 1:
                continue
            rectangle = cv2.minAreaRect(np.asarray(expanded[0], dtype=np.float32) / 16)
            if min(rectangle[1]) < 5:
                continue
            corners = cv2.boxPoints(rectangle)
            by_x = sorted(corners, key=lambda point: point[0])
            left, right = by_x[:2], by_x[2:]
            top_left, bottom_left = sorted(left, key=lambda point: point[1])
            top_right, bottom_right = sorted(right, key=lambda point: point[1])
            quad = np.asarray([top_left, top_right, bottom_right, bottom_left], dtype=np.float32)
            quad *= np.array([width / new_width, height / new_height], dtype=np.float32)
            quad[:, 0] = quad[:, 0].clip(0, width - 1)
            quad[:, 1] = quad[:, 1].clip(0, height - 1)
            boxes.append(quad)
        return boxes

    def recognize_line(self, image, quad):
        crop_width = max(2, round(max(np.linalg.norm(quad[1] - quad[0]), np.linalg.norm(quad[2] - quad[3]))))
        crop_height = max(2, round(max(np.linalg.norm(quad[3] - quad[0]), np.linalg.norm(quad[2] - quad[1]))))
        destination = np.array([[0, 0], [crop_width, 0], [crop_width, crop_height], [0, crop_height]], np.float32)
        transform = cv2.getPerspectiveTransform(quad, destination)
        crop = cv2.warpPerspective(image, transform, (crop_width, crop_height), borderMode=cv2.BORDER_REPLICATE)
        natural_width = math.ceil(crop_width * 48 / crop_height)
        tensor_width = 320 if self.fixed else min(1280, max(320, math.ceil(natural_width / 8) * 8))
        content_width = min(natural_width, tensor_width)
        resized = cv2.resize(crop, (content_width, 48))
        tensor = np.zeros((1, 3, 48, tensor_width), dtype=np.float32)
        tensor[0, :, :, :content_width] = resized.transpose(2, 0, 1).astype(np.float32) / np.float32(127.5) - 1
        scores = self.predict(1, tensor)[0]
        if scores.shape[1] != len(self.characters):
            raise ValueError(f"Model produced {scores.shape[1]} classes, dictionary has {len(self.characters)}")

        # Keep the centers of CTC emissions and place boundaries halfway between adjacent emissions.
        classes = scores.argmax(axis=1)
        starts = np.r_[0, np.flatnonzero(classes[1:] != classes[:-1]) + 1]
        ends = np.r_[starts[1:], len(classes)]
        entries = []
        for start, end in zip(starts, ends):
            label = classes[start]
            if label == 0:
                continue
            peak = start + int(scores[start:end, label].argmax())
            center = min(crop_width, (peak + 0.5) / len(classes) * tensor_width / content_width * crop_width)
            entries.append((self.characters[label], center))
        text = "".join(character for character, _ in entries)
        if not text.strip():
            return None
        centers = [center for _, center in entries]
        cuts = [0.0] + [(left + right) / 2 for left, right in zip(centers, centers[1:])] + [float(crop_width)]
        inverse = np.linalg.inv(transform)
        image_height, image_width = image.shape[:2]
        character_boxes = []
        for left, right in zip(cuts, cuts[1:]):
            corners = np.array([[[left, 0], [right, 0], [right, crop_height], [left, crop_height]]], np.float32)
            source = cv2.perspectiveTransform(corners, inverse)[0]
            character_boxes.append(normalized_box(source, image_width, image_height))
        return {"text": text, "box": normalized_box(quad, image_width, image_height), "characterBoxes": character_boxes}

    def run(self, image):
        if self.fixed:
            image = cv2.cvtColor(image, cv2.COLOR_BGR2RGB)
        return [line for quad in self.detect(image) if (line := self.recognize_line(image, quad))]


def normalized_box(points, width, height):
    left, top = points.min(axis=0)
    right, bottom = points.max(axis=0)
    return [float(left / width), float(1 - bottom / height),
            float((right - left) / width), float((bottom - top) / height)]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("version", choices=("v5", "v6"))
    parser.add_argument("assets", type=Path)
    parser.add_argument("fixtures", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--first", choices=("word", "region"))
    parser.add_argument("--compiled-v5", type=Path)
    parser.add_argument("--v6-detection", choices=("small", "medium"), default="small")
    parser.add_argument("--v6-recognition", choices=("small", "medium"), default="small")
    args = parser.parse_args()
    if args.compiled_v5 and args.version != "v5":
        parser.error("--compiled-v5 is only available for v5")
    if args.version != "v6" and (args.v6_detection != "small" or args.v6_recognition != "small"):
        parser.error("--v6-detection and --v6-recognition are only available for v6")
    cv2.setNumThreads(1)
    samples = json.loads((args.fixtures / "samples.json").read_text())
    images = {sample["id"]: cv2.imread(str(args.fixtures / (sample["id"] + ".png"))) for sample in samples}
    assert all(image is not None for image in images.values())

    # Load backend modules before timing startup, as the Swift runner does for Vision.
    if args.version == "v5":
        import coremltools
    else:
        import onnxruntime

    start = perf_counter()
    engine = Paddle(args.version, args.assets, args.compiled_v5, args.v6_detection, args.v6_recognition)
    engine.run(images["en-word-standard"])
    output = []

    def record(sample, profile, phase, started):
        try:
            lines = engine.run(images[sample["id"]])
            error = None
        except Exception as exc:
            lines = []
            error = str(exc)
        output.append({"id": sample["id"], "profile": profile, "phase": phase,
                       "milliseconds": (perf_counter() - started) * 1000, "lines": lines, "error": error})

    if args.first:
        sample = next(sample for sample in samples if sample["id"] == f"en-{args.first}-standard")
        record(sample, "default", "process-first", start)
    else:
        record(samples[0], "default", "startup-first", start)
        for profile in ("default", "ordered"):
            for _ in range(args.rounds):
                for sample in samples:
                    record(sample, profile, "warm", perf_counter())
    assert output and any(run["lines"] for run in output), output[:1]
    args.output.write_text(json.dumps(output, ensure_ascii=False))


if __name__ == "__main__":
    main()
