#!/usr/bin/env python3
"""Builds words.mxw, the language model that reads what a request feels like (needs: pip
install numpy onnx).

    python3 export_words.py model.onnx tokenizer.json heads.npz OUT.mxw

model.onnx, tokenizer.json: https://huggingface.co/thenlper/gte-small (MIT license).
heads.npz: what is read from the 384 numbers of a text. An array NAME of outputs x (384 + 1), the
shift last, is a plain matrix; NAME.points, .weights, .shift and .sharp (made by train_feelings.py)
compare the text with known points and mix what those say.

OUT.mxw is read by Source/AIPlaylist/MusicModel/mx_words.c (little-endian):
    "MXW1", u32 version (1), u32 words, u32 dim, u32 layers, u32 heads, u32 inner, u32 positions,
    u32 heads, u32 their outputs (8 of them, unused ones 0), u32 bytes of words, u32 points a head
    compares with (8, 0: a plain matrix), f32 how sharply (8)
    the words, each ended by a 0; padding to a multiple of 16
    matrices: a 32-bit float scale a row, then the rows as signed bytes; other tensors as
    32-bit floats; each padded to a multiple of 16. The order is that of the calls below.
A head with points reads: shift + the sum over its points of weight * e^(sharp * (text . point - 1)).
"""
import json
import struct
import sys

import numpy as np

POSITIONS = 64


def main(onnx_path, tokenizer_path, heads_path, out_path):
    import onnx
    from onnx import numpy_helper
    graph = onnx.load(onnx_path).graph
    named = {t.name: numpy_helper.to_array(t).astype(np.float32) for t in graph.initializer}
    # Linear layers lose their names in the export: the weight is what the layer's MatMul multiplies by.
    for node in graph.node:
        if node.op_type == "MatMul":
            for i in node.input:
                if i in named and i.startswith("onnx::"):
                    named[node.name.strip("/").replace("/MatMul", "").replace("/", ".") + ".weight"] = named[i].T

    def get(name):
        hits = [v for k, v in named.items() if k.endswith(name)]
        assert len(hits) == 1, (name, len(hits))
        return hits[0]

    words = get("embeddings.word_embeddings.weight")
    count, dim = words.shape
    layers = sum(k.endswith("intermediate.dense.weight") for k in named)
    inner = get("layer.0.intermediate.dense.weight").shape[0]
    vocab = json.load(open(tokenizer_path))["model"]["vocab"]
    names = sorted(vocab, key=vocab.get)
    assert [vocab[n] for n in names] == list(range(count))
    text = b"".join(n.encode() + b"\0" for n in names)

    body = []

    def pad(data):
        body.append(data + bytes(-len(data) % 16))

    def plain(a):
        pad(np.ascontiguousarray(a, dtype="<f4").tobytes())

    def matrix(a):
        scale = np.maximum(np.abs(a).max(1), 1e-12) / 127
        plain(scale)
        pad(np.round(a / scale[:, None]).astype(np.int8).tobytes())

    matrix(words)
    plain(get("embeddings.position_embeddings.weight")[:POSITIONS] + get("embeddings.token_type_embeddings.weight")[0])
    plain(get("embeddings.LayerNorm.weight"))
    plain(get("embeddings.LayerNorm.bias"))
    for i in range(layers):
        p = f"layer.{i}."
        for part, norm in (("attention.self.query", 0), ("attention.self.key", 0), ("attention.self.value", 0),
                           ("attention.output.dense", "attention.output.LayerNorm"), ("intermediate.dense", 0),
                           ("output.dense", "output.LayerNorm")):
            whole = p + part
            exact = [k for k in named if k.endswith("encoder." + whole + ".weight")]
            assert len(exact) == 1, (whole, exact)
            matrix(named[exact[0]])
            plain(named[[k for k in named if k.endswith("encoder." + whole + ".bias")][0]])
            if norm:
                for kind in ("weight", "bias"):
                    plain(named[[k for k in named if k.endswith("encoder." + p + norm + "." + kind)][0]])
    given = np.load(heads_path)
    outputs, points, sharp = [], [], []
    for name in dict.fromkeys(k.split(".")[0] for k in given.files):
        if name in given.files:
            assert given[name].shape[1] == dim + 1
            plain(given[name])
            outputs.append(len(given[name]))
            points.append(0)
            sharp.append(0.0)
        else:
            known, weights, shift = (given[f"{name}.{part}"].astype(np.float32) for part in ("points", "weights", "shift"))
            assert known.shape[1] == dim and weights.shape == (len(shift), len(known))
            matrix(known)
            plain(weights)
            plain(shift)
            outputs.append(len(shift))
            points.append(len(known))
            sharp.append(float(given[f"{name}.sharp"]))
    unused = [0] * (8 - len(outputs))
    head = struct.pack("<4s8I8II8I8f", b"MXW1", 1, count, dim, layers, dim // 32, inner, POSITIONS, len(outputs), *outputs, *unused,
                       len(text), *points, *unused, *sharp, *unused)
    with open(out_path, "wb") as f:
        start = head + text
        f.write(start + bytes(-len(start) % 16) + b"".join(body))
        print(f"wrote {out_path}: {f.tell() / 1e6:.1f} MB, {count} words, {layers} layers, heads {outputs}")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
