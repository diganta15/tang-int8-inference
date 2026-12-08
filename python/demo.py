"""Run the included digit samples without a Verilog simulator or dataset download."""
import numpy as np
from reference import ROOT, infer

if __name__=='__main__':
    model=dict(np.load(ROOT/'model/model.npz'))
    samples=np.load(ROOT/'model/samples.npz')
    _,scores=infer(samples['x'],model)
    predictions=scores.argmax(axis=1)
    for i,(expected,predicted) in enumerate(zip(samples['labels'],predictions)):
        print(f'Sample {i:02d}: expected {expected}, predicted {predicted}')
    print(f'Correct: {sum(predictions==samples["labels"])}/{len(predictions)} supplied samples')
