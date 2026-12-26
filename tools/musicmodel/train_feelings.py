#!/usr/bin/env python3
"""Builds feelings.mxf: reads how wild and how happy a song is from the fingerprint the music
model saves with it (Source/AIPlaylist/MusicModel/mx_feel.h has the format).

    python3 train_feelings.py pmemo.npz deam.npz OUT/feelings.mxf

Each npz holds songs people rated: `prints` (songs x 1280, the fingerprints of the app's own
listening code), `moods` (songs x 2: energy and mood as worked out from the model's yes/no moods,
YTMUSoundLabels) and `ratings` (songs x 2, any scale). Needs: pip install numpy.

Learned from:
- PMEmo, 767 choruses of popular songs. Zhang et al., "The PMEmo Dataset for Music Emotion
  Recognition", ICMR 2018. https://github.com/HuiZhangDB/PMEmo
- DEAM, songs of many kinds. Aljanaki, Yang and Soleymani, "Developing a benchmark for emotional
  analysis of music", PLoS ONE 2017. https://cvml.unige.ch/databases/DEAM/ (CC BY-NC)

Agreement with people (1 is perfect) on songs left out of the learning, energy and mood:
popular songs 0.82 and 0.76 (the yes/no moods alone: 0.50 and 0.27), DEAM 0.80 and 0.72 (0.67 and
0.50). Taught on popular songs only, DEAM 0.68 and 0.60. On 184 Turkish songs, which are in
neither, happy ones come before sad ones for 95% of the pairs (93%), and lively ones are heard
as lively for 62% (16%: the yes/no moods hear most of them as calm).
"""
import struct
import sys

import numpy as np

HOLD = 3000  # how strongly the weights are held back; the best on songs left out of the learning
# The yes/no moods still count for some: it holds up better on kinds of music that weren't taught.
MOODS = 0.25
# Scores to the app's 0-1: how far they spread, and the middle, set between songs people described
# as calm and as energetic, and as sad and as happy.
SPREAD = 0.22
MIDDLE = np.array([-0.05, 0.2])


def unit(prints):
    prints = np.asarray(prints, float)
    return prints / np.linalg.norm(prints, axis=1, keepdims=True)


def learn(sets):
    """What to add up for energy and mood: weights (1280 x 2), what a mood counts for (2) and
    biases (2)."""
    x = np.concatenate([unit(p) for p, _, _ in sets])
    moods = np.concatenate([m for _, m, _ in sets])
    y = np.concatenate([(r - r.mean(0)) / r.std(0) for _, _, r in sets])
    mean, spread = x.mean(0), x.std(0) + 1e-9
    a = (x - mean) / spread
    w = a.T @ np.linalg.solve(a @ a.T + HOLD * np.eye(len(a)), y - y.mean(0)) / spread[:, None]
    w /= (x @ w).std(0)
    old = MOODS / moods.std(0)
    scale = SPREAD / (x @ w + moods * old).std(0)
    b = 0.5 - (mean @ w + moods.mean(0) * old) * scale - MIDDLE * SPREAD
    return w * scale, old * scale, b


def says(learned, prints, moods):
    w, old, b = learned
    return np.clip(unit(prints) @ w + moods * old + b, 0, 1)


def left_out(sets, parts=10):
    """How well it agrees with people about songs it wasn't taught."""
    folds = [np.random.default_rng(i).integers(0, parts, len(s[0])) for i, s in enumerate(sets)]
    said = [np.zeros_like(r) for _, _, r in sets]
    for part in range(parts):
        learned = learn([[v[f != part] for v in s] for s, f in zip(sets, folds)])
        for (p, m, _), f, out in zip(sets, folds, said):
            out[f == part] = says(learned, p[f == part], m[f == part])
    return [[np.corrcoef(o[:, i], r[:, i])[0, 1] for i in (0, 1)]
            for o, (_, _, r) in zip(said, sets)]


def load(path):
    z = np.load(path)
    return z['prints'], np.asarray(z['moods'], float), np.asarray(z['ratings'], float)


if __name__ == '__main__':
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sets = [load(p) for p in sys.argv[1:-1]]
    for path, (energy, mood) in zip(sys.argv[1:], left_out(sets)):
        print('%s: energy %.2f, mood %.2f' % (path, energy, mood))
    w, old, b = learn(sets)
    typical = np.concatenate([m for _, m, _ in sets]).mean(0)
    with open(sys.argv[-1], 'wb') as f:
        f.write(b'MXF1' + struct.pack('<i', len(w)))
        for i in (0, 1):
            f.write(np.concatenate([[b[i], old[i], typical[i]], w[:, i]]).astype('<f4').tobytes())
