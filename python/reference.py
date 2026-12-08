"""Integer arithmetic contract shared by exporter and RTL tests."""
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parents[1]

def round_away(x):
    return np.sign(x) * np.floor(np.abs(x) + 0.5)

def input_quantize(images):
    # Input pixels are uint8 0..255. Real input scale is 1/128.
    return np.clip(round_away(images.astype(np.float64) * 128 / 255), 0, 127).astype(np.int8)

def infer(x, model):
    x = np.asarray(x, dtype=np.int64)
    a = x @ model['w1'].astype(np.int64).T + model['b1']
    shift = int(model['shift'])
    # ReLU permits simpler rounding: negative values become zero first.
    h = np.clip((np.maximum(a, 0) + (1 << (shift-1))) >> shift, 0, 127).astype(np.int8)
    scores = h.astype(np.int64) @ model['w2'].astype(np.int64).T + model['b2']
    if np.any(np.abs(a) >= 2**31) or np.any(np.abs(scores) >= 2**31):
        raise OverflowError('INT32 accumulator overflow')
    return h, scores

def write_hex(path, values, bits):
    mask = (1 << bits) - 1
    # Object dtype preserves Python integers above 2**63 exactly. Mixed large
    # unsigned words must never be inferred as float64 (which loses low bits).
    Path(path).write_text(''.join(f'{int(v)&mask:0{bits//4}x}\n' for v in np.asarray(values,dtype=object).flat))

def export(model, directory):
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    np.savez(directory/'model.npz', **model)
    for name in ('w1', 'w2'):
        w = model[name]
        # Each 64-bit word holds eight output-neuron weights; lane 0 is LSB.
        words = []
        for base in range(0, len(w), 8):
            for i in range(w.shape[1]):
                words.append(sum((int(w[j,i]) & 255) << (8*(j-base))
                                 for j in range(base, min(base+8, len(w)))))
        write_hex(directory/f'{name}.hex', words, 64)
    write_hex(directory/'b1.hex', model['b1'], 32)
    write_hex(directory/'b2.hex', np.pad(model['b2'], (0,6)), 32)
    (directory/'config.vh').write_text(f"`define HIDDEN_SHIFT {int(model['shift'])}\n")
