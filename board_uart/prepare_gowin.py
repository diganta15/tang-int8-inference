"""Generate a separate core copy with absolute Docker model paths."""
from pathlib import Path, PurePosixPath
import argparse
ROOT=Path(__file__).resolve().parents[1]
ap=argparse.ArgumentParser(description=__doc__)
ap.add_argument('--container-root',default='/home/gowin/projects/int8_mlp')
args=ap.parse_args()
base=PurePosixPath(args.container_root)
if not base.is_absolute() or any(c in str(base) for c in ('"','\n','\r','\\')):
    ap.error('Use a plain absolute Linux path inside the Docker container')
source=(ROOT/'rtl/mlp_core.sv').read_text()
for name in ('config.vh','w1.hex','w2.hex','b1.hex','b2.hex'):
    if not (ROOT/'model'/name).is_file(): raise FileNotFoundError(ROOT/'model'/name)
    old=f'"model/{name}"'
    if old not in source: raise ValueError(f'Expected {old} in original rtl/mlp_core.sv; keep that simulation source unmodified')
    source=source.replace(old,f'"{base}/model/{name}"')
out=ROOT/'board_uart/generated';out.mkdir(exist_ok=True)
(out/'mlp_core.sv').write_text(source)
print('Generated:',out/'mlp_core.sv')
print('In Gowin remove the old mlp_core.sv project entry, then add:')
for name in ('generated/mlp_core.sv','rtl/uart_8n1.sv','rtl/mlp_uart_top.sv','constraints/primer25k.cst','constraints/primer25k.sdc'):
    print(base/'board_uart'/name)
print('Set top module: mlp_uart_top. Retain the device selection that synthesized successfully.')
