"""Generate independent dot-product test vectors and run the full RTL simulation."""
import os
import shlex
import shutil
import subprocess
import numpy as np
from reference import ROOT, infer, write_hex

def main():
    os.chdir(ROOT)
    model=dict(np.load(ROOT/'model/model.npz'))
    # Check the serialized ROM bytes independently, including words > 2**63.
    for name in ('w1','w2'):
        weights=model[name]
        words=[int(line,16) for line in (ROOT/f'model/{name}.hex').read_text().splitlines()]
        for j in range(((len(weights)+7)//8)*8):
            for i in range(weights.shape[1]):
                byte=(words[(j//8)*weights.shape[1]+i]>>(8*(j%8)))&255
                expected=(int(weights[j,i])&255) if j<len(weights) else 0
                assert byte==expected, f'{name} packed byte mismatch at {j},{i}'
        bias=model['b'+name[-1]].astype(np.int64)
        bound=128*np.abs(weights.astype(np.int64)).sum(axis=1)+np.abs(bias)
        assert np.all(bound<2**31), f'{name}: possible INT32 overflow'
    samples=np.load(ROOT/'model/samples.npz')
    rng=np.random.default_rng(2501)
    extra=np.concatenate([np.zeros((1,784),np.int8), np.full((1,784),127,np.int8),
                           np.full((1,784),-128,np.int8), rng.integers(-128,128,(5,784),dtype=np.int8)])
    x=np.concatenate([samples['x'],extra])
    hidden,scores=infer(x,model)
    # Scalar-loop cross-check does not depend on the vectorized matrix product.
    for case in (0,len(x)-1):
        for j in range(64):
            acc=int(model['b1'][j])+sum(int(x[case,i])*int(model['w1'][j,i]) for i in range(784))
            q=min(127,max(0,(max(acc,0)+(1<<(int(model['shift'])-1)))>>int(model['shift'])))
            assert q==int(hidden[case,j])
        for j in range(10):
            assert int(scores[case,j])==int(model['b2'][j])+sum(int(hidden[case,i])*int(model['w2'][j,i]) for i in range(64))
    build=ROOT/'build'; build.mkdir(exist_ok=True)
    for name,values,bits in [('inputs',x,8),('hidden',hidden,8),('scores',scores,32),('predictions',scores.argmax(axis=1),8)]:
        write_hex(build/f'{name}.hex',values,bits)
    compiler=shlex.split(os.environ.get('IVERILOG','iverilog'))
    runtime=shlex.split(os.environ.get('VVP','vvp'))
    if not shutil.which(compiler[0]) or not shutil.which(runtime[0]):
        raise SystemExit('Python checks passed. Install Icarus Verilog (iverilog and vvp) to run RTL checks.')
    subprocess.run(compiler+['-g2012','-Wall','-I.','-s','tb_mlp',f'-Ptb_mlp.CASES={len(x)}',
                            '-o','build/mlp.vvp','rtl/mlp_core.sv','sim/tb_mlp.sv'],check=True)
    subprocess.run(runtime+['build/mlp.vvp'],check=True,timeout=120)

if __name__=='__main__': main()
