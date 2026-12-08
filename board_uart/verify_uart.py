"""Bit-level UART tests. Requires numpy and Icarus Verilog."""
from pathlib import Path
import os, subprocess, sys
import numpy as np
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'python'))
from reference import infer, write_hex
out=ROOT/'board_uart/build'; out.mkdir(exist_ok=True)
x=np.load(ROOT/'model/samples.npz')['x'][:2]
_,scores=infer(x,np.load(ROOT/'model/model.npz'))
write_hex(out/'uart_x.hex',x,8)
write_hex(out/'uart_scores.hex',scores,32)
write_hex(out/'uart_pred.hex',np.argmax(scores,axis=1),8)
extra=['-B',os.environ['IVERILOG_BASE']] if 'IVERILOG_BASE' in os.environ else []
for cpb in (8,434):
 exe=out/f'uart_{cpb}.vvp'
 subprocess.run([os.environ.get('IVERILOG','iverilog'),*extra,'-g2012','-s','tb_uart',f'-Ptb_uart.CPB={cpb}',
  '-o',str(exe),'rtl/mlp_core.sv','board_uart/rtl/uart_8n1.sv',
  'board_uart/rtl/mlp_uart_top.sv','board_uart/sim/tb_uart.sv'],cwd=ROOT,check=True)
 subprocess.run([os.environ.get('VVP','vvp'),str(exe)],cwd=ROOT,check=True)
print('PASS: UART wrapper at accelerated and production baud divisors.')
