#!/usr/bin/env python3
"""Teaches the language model what everyday words feel like (needs: pip install numpy
onnxruntime tokenizers).

    python3 train_feelings.py model.onnx tokenizer.json feelings.txt OUT.npz

model.onnx, tokenizer.json: https://huggingface.co/thenlper/gte-small (MIT license).
OUT.npz goes into export_words.py. Words are compared with every phrase of feelings.txt, and
the feelings of the likeliest ones are mixed (kernel ridge regression). Read from a text:
energy, mood (0 to 1), and whether it says anything about the energy, about the mood
(over 0.5: it does).
"""
import sys

import numpy as np

SHARP, SMOOTH = 8.0, 0.1  # best at phrases left out of the training


def phrases(path):
    texts, wants = [], []
    for line in open(path, encoding="utf-8"):
        if line.startswith("#") or ":" not in line:
            continue
        numbers, _, rest = line.partition(":")
        energy, mood = numbers.split()
        want = [float(energy.strip("~")), float(mood.strip("~")), energy[0] != "~", mood[0] != "~"]
        for text in rest.split(";"):
            if text.strip():
                texts.append(text.strip())
                wants.append(want)
    return texts, np.array(wants, float)


def encoder(model, tokenizer):
    import onnxruntime
    from tokenizers import Tokenizer
    session = onnxruntime.InferenceSession(model, providers=["CPUExecutionProvider"])
    split = Tokenizer.from_file(tokenizer)
    split.no_padding()
    split.no_truncation()
    names = [i.name for i in session.get_inputs()]

    def encode(texts):
        out = []
        for text in texts:
            ids = np.array([split.encode(text).ids], dtype=np.int64)
            feed = {"input_ids": ids, "attention_mask": np.ones_like(ids), "token_type_ids": np.zeros_like(ids)}
            v = session.run(None, {k: feed[k] for k in names})[0][0].mean(0)
            out.append(v / np.linalg.norm(v))
        return np.array(out)
    return encode


def main(model, tokenizer, path, out):
    texts, wants = phrases(path)
    points = encoder(model, tokenizer)(texts)
    shift = wants.mean(0)
    near = np.exp(SHARP * (points @ points.T - 1))
    weights = np.linalg.solve(near + SMOOTH * np.eye(len(points)), wants - shift).T
    np.savez(out, **{"feelings.points": points, "feelings.weights": weights, "feelings.shift": shift, "feelings.sharp": SHARP})
    print(f"{len(texts)} phrases")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
