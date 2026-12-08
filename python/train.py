"""Train 784-64-10 MNIST MLP using NumPy; export power-of-two INT8 model."""
import os
os.environ.setdefault('OPENBLAS_NUM_THREADS', '2')
import argparse
import gzip
import hashlib
import json
import urllib.request
import numpy as np
from reference import ROOT, input_quantize, infer, round_away, export

FILES = {
 'train-images-idx3-ubyte.gz': 'f68b3c2dcbeaaa9fbdd348bbdeb94873',
 'train-labels-idx1-ubyte.gz': 'd53e105ee54ea40749a09fcbcd1e9432',
 't10k-images-idx3-ubyte.gz': '9fb629c4189551a2d022fa330f9573f3',
 't10k-labels-idx1-ubyte.gz': 'ec29112dd5afa0611ce80d1b7f02629c',
}

def dataset():
    d = ROOT/'data'; d.mkdir(exist_ok=True)
    arrays = []
    for name, md5 in FILES.items():
        p = d/name
        if not p.exists():
            print('Downloading', name, flush=True)
            with urllib.request.urlopen('https://storage.googleapis.com/cvdf-datasets/mnist/'+name, timeout=120) as response:
                p.write_bytes(response.read())
        raw = p.read_bytes()
        if hashlib.md5(raw).hexdigest() != md5:
            raise ValueError(f'Checksum mismatch: delete {p} and retry')
        raw = gzip.decompress(raw)
        image = 'images' in name
        a = np.frombuffer(raw, np.uint8, offset=16 if image else 8).copy()
        arrays.append(a.reshape(-1,784) if image else a)
    return arrays

def pow2_scale(a):
    return 2.0 ** np.ceil(np.log2(max(float(np.max(np.abs(a)))/127, 2**-24)))

def main():
    ap = argparse.ArgumentParser(); ap.add_argument('--epochs',type=int,default=5)
    args = ap.parse_args()
    if args.epochs < 1: ap.error('--epochs must be positive')
    x,y,xt,yt = dataset()
    xf = x.astype(np.float32)/255; tf = xt.astype(np.float32)/255
    rng = np.random.default_rng(25)
    p = [rng.normal(0,np.sqrt(2/784),(784,64)).astype(np.float32), np.zeros(64,np.float32),
         rng.normal(0,np.sqrt(2/64),(64,10)).astype(np.float32), np.zeros(10,np.float32)]
    m = [np.zeros_like(a) for a in p]; v = [a.copy() for a in m]; step=0
    for epoch in range(args.epochs):
        order = rng.permutation(len(x))
        for off in range(0,len(x),128):
            ix=order[off:off+128]; xb=xf[ix]; target=y[ix]
            h=np.maximum(xb@p[0]+p[1],0); z=h@p[2]+p[3]
            z-=z.max(axis=1,keepdims=True); dz=np.exp(z); dz/=dz.sum(axis=1,keepdims=True)
            dz[np.arange(len(ix)),target]-=1; dz/=len(ix)
            dh=(dz@p[2].T)*(h>0)
            grads=[xb.T@dh,dh.sum(axis=0),h.T@dz,dz.sum(axis=0)]
            step+=1
            for j,g in enumerate(grads):
                m[j]=.9*m[j]+.1*g; v[j]=.999*v[j]+.001*g*g
                p[j]-=.001*(m[j]/(1-.9**step))/(np.sqrt(v[j]/(1-.999**step))+1e-8)
        pred=(np.maximum(tf@p[0]+p[1],0)@p[2]+p[3]).argmax(axis=1)
        print(f'Epoch {epoch+1}: float test accuracy {np.mean(pred==yt):.4%}',flush=True)
    sx=1/128; s1=pow2_scale(p[0]); s2=pow2_scale(p[2])
    # Calibration uses training images only, with quantized inputs and layer 1 weights.
    w1=np.clip(round_away(p[0].T/s1),-127,127).astype(np.int8)
    b1=round_away(p[1]/(sx*s1)).astype(np.int32)
    calibration=np.maximum(input_quantize(x[:10000]).astype(np.int64)@w1.astype(np.int64).T+b1,0)*(sx*s1)
    sh=pow2_scale(calibration)
    shift=int(round(np.log2(sh/(sx*s1))))
    if not 1<=shift<=24: raise ValueError('Unsupported hidden shift')
    model=dict(w1=w1,b1=b1,w2=np.clip(round_away(p[2].T/s2),-127,127).astype(np.int8),
               b2=round_away(p[3]/(sh*s2)).astype(np.int32),shift=np.array(shift))
    export(model,ROOT/'model')
    _,scores=infer(input_quantize(xt),model)
    metrics=dict(seed=25,epochs=args.epochs,test_images=len(yt),float_accuracy=float(np.mean(pred==yt)),
                 int8_accuracy=float(np.mean(scores.argmax(axis=1)==yt)),input_scale=sx,
                 weight1_scale=float(s1),hidden_scale=float(sh),weight2_scale=float(s2),hidden_shift=shift)
    (ROOT/'model/metrics.json').write_text(json.dumps(metrics,indent=2)+'\n')
    # Small reproducible test set; no dataset download is needed for simulation.
    np.savez(ROOT/'model/samples.npz',x=input_quantize(xt[:32]),labels=yt[:32])
    print(json.dumps(metrics,indent=2))

if __name__=='__main__': main()
