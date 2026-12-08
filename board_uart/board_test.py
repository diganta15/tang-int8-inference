"""Check real board against exact INT8 Python reference over USB-C UART."""
from pathlib import Path
import argparse, struct, sys, time
import numpy as np
import serial
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'python'))
from reference import infer

def packet(command,payload=b''):
    body=bytes([command])+payload
    return b'\xa5\x5a'+body+bytes([sum(body)&255])

def read_exact(port,n):
    data=bytearray()
    deadline=time.monotonic()+3
    while len(data)<n and time.monotonic()<deadline:
        data.extend(port.read(n-len(data)))
    if len(data)!=n:
        raise TimeoutError(f'Expected {n} response bytes, received {len(data)}. Check port, bitstream, baud and reset.')
    return bytes(data)

def response(port):
    header=read_exact(port,3)
    if header[:2]!=b'\x5a\xa5':
        raise RuntimeError(f'Invalid response header {header.hex()}; check UART baud/firmware.')
    status=header[2]
    tail=read_exact(port,42 if status==1 else 1)
    if ((sum(header[2:])+sum(tail[:-1]))&255)!=tail[-1]:
        raise RuntimeError('Response checksum failed')
    if status not in (0,1):
        meaning={0xe1:'request checksum mismatch',0xe2:'incomplete packet or UART framing error',0xe3:'unknown command'}
        raise RuntimeError(f'FPGA error 0x{status:02x}: {meaning.get(status,"unknown")}')
    return status,tail[:-1]

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--port',required=True)
    ap.add_argument('--baud',type=int,default=115200)
    ap.add_argument('--count',type=int,default=32)
    ap.add_argument('--ping-only',action='store_true')
    args=ap.parse_args()
    if not 1<=args.count<=32: ap.error('--count must be 1..32')
    # Do not reset via DTR/RTS: use board S1 when an explicit reset is needed.
    with serial.Serial(args.port,args.baud,timeout=0.25,write_timeout=3,
                       rtscts=False,dsrdtr=False,xonxoff=False) as port:
        # Let any incomplete prior request expire and response drain.
        time.sleep(0.7); port.reset_input_buffer()
        port.write(packet(0));port.flush()
        status,_=response(port)
        if status!=0: raise RuntimeError('Expected ping reply')
        print('PASS: USB-C UART ping')
        if args.ping_only: return
        samples=np.load(ROOT/'model/samples.npz')
        model=np.load(ROOT/'model/model.npz')
        x=samples['x'][:args.count]
        _,expected=infer(x,model)
        for i,row in enumerate(x):
            begin=time.monotonic()
            port.write(packet(1,row.astype(np.int8).tobytes()));port.flush()
            status,payload=response(port)
            if status!=1: raise RuntimeError('Expected inference response')
            prediction=payload[0]
            actual=np.array(struct.unpack('<10i',payload[1:]),dtype=np.int64)
            if not np.array_equal(actual,expected[i]) or prediction!=int(np.argmax(expected[i])):
                raise AssertionError(f'Image {i}: FPGA {actual.tolist()} / prediction {prediction}; Python {expected[i].tolist()}')
            elapsed=(time.monotonic()-begin)*1000
            print(f'{i:02d}: prediction={prediction}, label={int(samples["labels"][i])}, all 10 scores exact; round trip {elapsed:.1f} ms')
        print(f'PASS: {len(x)} board inferences match Python exactly.')
        print('Round-trip time includes UART and host overhead; it is not core compute latency.')
if __name__=='__main__':
    main()
