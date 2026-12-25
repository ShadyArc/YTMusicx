#!/usr/bin/env python3
"""Builds styles.mxs: the last layer of MTG's Discogs-EffNet, which turns a song's saved
fingerprint into its 400 styles (Source/AIPlaylist/MusicModel/mx_styles.h has the format).

    python3 export_styles.py discogs-effnet-bsdynamic-1.onnx OUT/styles.mxs

Needs: pip install onnx numpy. The model is by the Music Technology Group, Universitat
Pompeu Fabra, under CC BY-NC-SA 4.0; the file made from it keeps that license.
"""
import struct
import sys

import numpy as np
import onnx
from onnx import numpy_helper

# Fingerprints are saved scaled to +-127. This is what 127 stood for in the middle one of 3,500
# songs. Using it for all of them puts the styles in the same order as each song's own does.
TYPICAL_PEAK = 0.546


def main(source, target):
    graph = onnx.load(source).graph
    tensors = {t.name: numpy_helper.to_array(t) for t in graph.initializer}
    last = [n for n in graph.node if n.op_type == 'Gemm'][-1]
    weights, bias = tensors[last.input[1]], tensors[last.input[2]]
    scale = np.abs(weights).max(1) / 127
    with open(target, 'wb') as f:
        f.write(b'MXS1' + struct.pack('<ii', *weights.shape))
        f.write(np.stack([scale * TYPICAL_PEAK / 127, bias], 1).astype('<f4').tobytes())
        f.write(np.rint(weights / scale[:, None]).astype('i1').tobytes())


if __name__ == '__main__':
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
