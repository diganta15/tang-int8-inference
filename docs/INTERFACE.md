# INT8 MLP — Core and USB-C UART Interface Contract

Updated **8 December 2026**. Applies to the v0.1 inference core and v0.2
UART wrapper. This document describes the implemented behavior; it does not
introduce new commands or change RTL.

The complete board design has passed timing at 50 MHz and matched Python
for all ten scores and predictions on 32 physical-board inputs. See
[../VALIDATION.md](../VALIDATION.md) for evidence and limits.

## 1. Two interface levels

| Interface | Intended caller | Purpose |
|---|---|---|
| `mlp_core` signals | Synchronous FPGA logic | Write input bytes, start inference, capture scores |
| `mlp_uart_top` UART | Ubuntu serial client | Send a complete image and receive prediction/scores over USB-C |

The board top connects the UART request parser to the core and buffers
scores before transmitting them. Core data/control ports are internal signals
in the board build; only clock, reset button, RX, and TX are external ports.

## 2. Core ports: `mlp_core`

All signals use one clock domain and are sampled on the rising clock edge.
`rst` is synchronous and active high. The standalone core contains neither
a clock generator nor an asynchronous-input synchronizer.

| Port | Direction | Width / type | Contract |
|---|---|---|---|
| `clk` | Input | 1 bit | Core clock |
| `rst` | Input | 1 bit | Synchronous reset and inference abort |
| `input_we` | Input | 1 bit | Write enable, accepted when not reset and not busy |
| `input_addr` | Input | 10 bits unsigned | Address 0–783; larger addresses are ignored |
| `input_data` | Input | 8 bits signed | Two's-complement INT8 input |
| `start` | Input | 1 bit | Sampled in IDLE; pulse for one clock cycle |
| `busy` | Output | 1 bit | Inference is in progress |
| `score_valid` | Output | 1 bit | Current score/index are valid |
| `score_index` | Output | 4 bits unsigned | Score index 0–9, emitted in ascending order |
| `score_data` | Output | 32 bits signed | Raw INT32 output score |
| `done` | Output | 1 bit | One-cycle completion pulse after all ten scores |
| `prediction` | Output | 4 bits unsigned | Final argmax valid with `done`, held until next inference/reset |

### Input loading and start

1. Keep `start=0` and wait until `busy=0`.
2. Write all 784 inputs to addresses 0–783, asserting `input_we` for each write.
3. Deassert `input_we` and pulse `start` for one cycle.
4. Capture every valid score and wait for `done` before the next transaction.

Drive signals early enough to meet setup/hold timing. Separate the last input
write and start for straightforward integration. The current RTL permits both
on the same edge while idle, but the UART wrapper does not rely on that case.

Writes while busy are ignored. Start commands outside IDLE are ignored and
are not queued. Holding `start` high can launch another inference when the
controller returns to IDLE; use a pulse, not a held level.

The bare core does not check that all inputs were written. The caller must
load a complete input. Weights are initialized with FPGA configuration and
cannot be updated through these ports.

### Output capture

There is no `ready` or backpressure signal. Capture `score_index` and
`score_data` on **every clock edge for which `score_valid` is high**.
Consecutive scores can be valid on consecutive cycles, so do not use only
the rising edge of `score_valid` to detect them. Gaps between score groups
are possible.

`prediction` can be provisional while output scores are emitted. Use its
value with `done` for the final class. Strict greater-than comparison keeps
the lowest index when scores tie. Do not interpret score data while
`score_valid=0` as a new output.

### Core reset

Reset aborts the current inference and clears controller/output state and
accumulators. It does not clear input RAM, hidden RAM, or weight/bias ROMs.
Reload all 784 inputs after an aborted transaction. Hidden RAM is fully
rewritten before the next second-layer calculation. The core has no watchdog.

## 3. Compute schedule and memories

The fixed network is **784 → 64 ReLU → 10**, with eight signed INT8 MAC lanes.
Each group initializes eight biases, then iterates FETCH and MAC over inputs:

- FETCH performs synchronous activation and packed-weight reads.
- MAC consumes the registered values and updates all eight accumulators.
- STORE writes hidden activations or emits output scores, one lane per cycle.
- FINISH deasserts busy and pulses done after all groups complete.

Layer 1 has eight groups of eight neurons. Layer 2 has two groups; the last
six lanes are padding and do not emit scores. This is a two-cycle-per-input
FETCH/MAC schedule, not a one-MAC-step-per-cycle pipeline.

| Storage | Logical organization |
|---|---|
| Input RAM | 784 signed 8-bit values |
| Hidden RAM | 64 signed 8-bit values; ReLU limits them to 0–127 |
| Layer 1 weight ROM | 6,272 words × 64 bits |
| Layer 2 weight ROM | 128 words × 64 bits, including padding |
| Layer 1 biases | 64 signed 32-bit entries |
| Layer 2 biases | 16 signed 32-bit entries, last six zero |
| Accumulators | Eight signed 32-bit lanes |

For a layer with `N` inputs:

```text
ROM address = group * N + input_index
output neuron = group * 8 + lane
weight for lane L = ROM_word[8*L +: 8]
```

Lane 0 occupies bits 7:0. Each byte is interpreted as signed two's complement.
Unused second-layer weights and biases are zero. Actual physical RAM/DSP
allocation depends on Gowin mapping; use the relevant build report.

The core testbench reports **12,891 cycles** per inference for this design.
At 50 MHz that corresponds to **257.82 µs**, calculated rather than directly
measured on the physical board. Input loading and UART response time are
excluded.

## 4. Numeric contract and preprocessing

For output neuron `j`:

```text
acc[j] = bias[j] + sum(input[i] * weight[j][i])
```

Inputs/weights are INT8, products INT16, and biases/accumulators INT32.
The exporter uses weights in −127…127; the RTL also supports signed input
bytes in −128…127.

For the supplied MNIST model, convert uint8 grayscale pixels with:

```text
q = min(127, round_half_up(pixel * 128 / 255))
```

Use `python/reference.py::input_quantize` for this conversion. Flatten a
28×28 image in row-major order: `address = row*28 + column`. The bundled
`model/samples.npz` inputs are already quantized. No mean/std normalization
is applied by the current reference.

The FPGA performs no cropping, resizing, centering, image decoding, or input
quantization. Those operations belong on the host. Sending raw 0–255 pixels
as input bytes will interpret values above 127 as negative and will not
reproduce the trained model's expected inputs.

Hidden activation:

```text
h = min(127, (max(acc, 0) + 2^(HIDDEN_SHIFT - 1)) >> HIDDEN_SHIFT)
```

`HIDDEN_SHIFT` is exported in `model/config.vh`; it is **11** for the supplied
model. The implementation assumes a positive shift. A 33-bit temporary holds
the rounding addition. Final-layer scores remain INT32 with a shared scale;
they are logits, not probabilities. No softmax is performed.

The conservative unbiased 784-term bound is `784 * 128 * 127 = 12,744,704`.
Biases must also leave INT32 headroom. RTL accumulation wraps on overflow;
it does not saturate. The reference checks intermediate/final ranges and
rejects overflow conditions. Revalidate per-neuron bounds when replacing
weights or biases.

## 5. Board ports, clock and reset

Top module: **`mlp_uart_top`**. Mapping for core revision 52300 and Dock 60033:

| Port | Direction | FPGA ball | Purpose |
|---|---|---|---|
| `clk` | Input | E2 | Core board's 50 MHz oscillator |
| `reset_btn` | Input | H11 | S1, active high, pulldown |
| `uart_rx` | Input | B3 | BL616 debugger TX → FPGA RX |
| `uart_tx` | Output | C3 | FPGA TX → BL616 debugger RX |

All ports use LVCMOS33. UART reaches the PC through the dock's programming
USB-C connector; no external adapter or jumper wire is required.

| Parameter | Default | Meaning |
|---|---:|---|
| `CLK_HZ` | 50,000,000 | Describes supplied oscillator frequency; does not generate a clock |
| `BAUD` | 115,200 | Nominal UART bit rate |
| `RX_TIMEOUT_CLKS` | 25,000,000 | Approximately 0.5 s receive interbyte timeout |
| `RESET_HOLD_CLKS` | 65,536 | Approximately 1.31 ms reset stretch |

`CPB = (CLK_HZ + BAUD/2) / BAUD`, with integer division, gives **434 clocks
per bit** and approximately 115207.37 actual baud at 50 MHz. Both UART blocks
use this divider. Arbitrary parameter combinations have not been validated;
the UART receiver requires a usable half-bit sampling interval.

The reset button uses two synchronizer stages. While its synchronized value
is high, the reset counter stays at zero. After release, the counter advances
through the hold interval. Its initialized value also provides startup reset.
This is reset synchronization/stretching, not a general-purpose button debounce
interface. RX has its own two-stage synchronizer.

Reset aborts a request, core computation, or response. TX returns high under
reset. The host may receive a truncated frame and must start a new transaction.
The wrapper does not clear every RAM/reply-buffer byte on reset; a valid new
inference rewrites the data it uses.

The supplied SDC constrains `clk_50m` to 20 ns. Enable CPU/SSPI regular-I/O
options in Gowin to release E2, while retaining JTAG. See the project README
for configuration and the verified USB driver workaround.

## 6. UART transport contract

- **115200 baud, 8 data bits, no parity, one stop bit (8N1).**
- Idle line is high; data bits within each byte are sent least-significant first.
- No RTS/CTS, XON/XOFF, or other flow control.
- One request outstanding at a time; wait for its complete response.
- No automatic streaming, request queue, sequence number, or protocol version field.
- Bytes received during computation, response checksum generation, or response
  transmission are discarded; they are not queued and do not generate a busy error.

This is a binary protocol. Do not append ASCII newlines or send hexadecimal
text characters in place of raw bytes.

## 7. Request byte layouts

All offsets below are zero-based. Constants are hexadecimal.

### Ping request — 4 bytes

| Offset | Value | Meaning |
|---:|---|---|
| 0 | `A5` | First sync byte |
| 1 | `5A` | Second sync byte |
| 2 | `00` | Ping command |
| 3 | `00` | Checksum |

Exact request: `A5 5A 00 00`.

### Inference request — 788 bytes

| Offset | Length | Meaning |
|---:|---:|---|
| 0 | 1 | `A5` |
| 1 | 1 | `5A` |
| 2 | 1 | Command `01` |
| 3–786 | 784 | Quantized signed INT8 image, row-major |
| 787 | 1 | Checksum |

Signed values are transmitted as their two's-complement byte patterns.
For example, −1 is `FF` and −128 is `80`. Normal quantized MNIST pixels
from the supplied preprocessing are 0–127.

Request checksum:

```text
checksum = (command + sum(payload_bytes_as_unsigned)) & 0xFF
```

Sync bytes are excluded. For an all-zero image, the checksum is `01`.
For an unknown command, the current parser returns E3 immediately after the
command byte; it does not wait for a hypothetical payload or checksum.

## 8. Response byte layouts

Every response begins `5A A5`. These are returned in the opposite order
from the request sync bytes.

### Pong or error response — 4 bytes

| Offset | Meaning |
|---:|---|
| 0 | `5A` |
| 1 | `A5` |
| 2 | Status |
| 3 | Checksum; equal to status because there is no payload |

| Status | Meaning | Exact response |
|---|---|---|
| `00` | Pong | `5A A5 00 00` |
| `E1` | Request checksum mismatch | `5A A5 E1 E1` |
| `E2` | Receive timeout or UART framing error during a request | `5A A5 E2 E2` |
| `E3` | Unknown command | `5A A5 E3 E3` |

### Inference response — 45 bytes

| Offset | Length | Meaning |
|---:|---:|---|
| 0 | 1 | `5A` |
| 1 | 1 | `A5` |
| 2 | 1 | Status `01` |
| 3 | 1 | Prediction 0–9; upper four bits zero |
| 4–43 | 40 | Ten signed INT32 scores in digit order 0–9 |
| 44 | 1 | Checksum |

Score `j` occupies offsets `4 + 4*j` through `7 + 4*j`, **least-significant
byte first**. For example, score −2 is transmitted `FE FF FF FF`.

Response checksum:

```text
checksum = (status + sum(payload_bytes_as_unsigned)) & 0xFF
```

For inference, payload includes prediction and all 40 score bytes. Sync bytes
and the checksum byte itself are excluded. The additive checksum is not a CRC
and cannot detect all corruption patterns.

## 9. Parser, errors and recovery

While idle, the parser ignores bytes until `A5`. It then waits for `5A`;
another `A5` preserves that wait, while any other byte returns it to idle.
Sync-looking bytes inside the fixed-length image payload are ordinary data;
there is no escaping.

Input RAM is written as payload bytes arrive, before checksum validation.
A corrupt or partial request can therefore overwrite part/all of input RAM,
but **inference starts only after all 784 bytes and a matching checksum**.
Every subsequent valid request rewrites all 784 entries.

The receive timeout runs while waiting for the second sync byte, command,
payload, or checksum. Each received valid byte resets it. It is an interbyte
inactivity timeout, not a total request-duration limit. Idle has no timeout.

A UART framing error during an active request or an expired receive timeout
returns E2. Framing errors while idle or busy are not reported by the packet
parser. Following a bad stop bit, the byte receiver waits for the RX line
to return high before accepting a new start bit.

E1/E2/E3 do not launch inference. The parser returns to idle after sending
the complete error response. The host must stop sending the failed request,
allow outstanding transmission/response to finish, and begin a fresh packet.
There is no retransmission or acknowledgment of each payload byte.

After an interrupted host session, discard stale received bytes only when no
valid transaction is outstanding. The provided client waits 0.7 s after opening
the port, clears its receive buffer, then pings. This allows a previous partial
request to time out under the default settings. For an uncertain state, S1
resets the wrapper; then wait for reset release and restart the exchange.

There is no core-computation watchdog. The 0.5 s timeout applies to receiving
a request, not waiting for `done`. If a future RTL change stalls computation,
the host will time out and the design may require reset.

## 10. Host implementation reference

`board_uart/board_test.py` contains the working packet builder and response
reader. It uses partial-read handling and validates header, checksum, status,
prediction, and scores. Its serial read timeout is 0.25 s per read, with a
3 s deadline in each `read_exact` operation; write timeout is 3 s. Those are
client choices, not fields in the wire protocol.

Encoding a prepared input and decoding a complete successful response:

```python
import struct
import numpy as np

# q is already quantized: shape (784,), signed INT8.
payload = np.asarray(q, dtype=np.int8).tobytes()
assert len(payload) == 784
body = bytes([0x01]) + payload
request = bytes([0xA5, 0x5A]) + body + bytes([sum(body) & 0xFF])

# frame must be read completely; handle 4-byte errors separately.
assert len(frame) == 45
assert frame[:3] == bytes([0x5A, 0xA5, 0x01])
assert (sum(frame[2:44]) & 0xFF) == frame[44]
prediction = frame[3]
assert 0 <= prediction <= 9
scores = struct.unpack('<10i', frame[4:44])
```

In application code, raise explicit exceptions for malformed frames rather
than depending on assertions, which can be disabled. Read the three-byte
response prefix first, then choose the remaining length from status: **42
more bytes for status 01**, otherwise **one more byte** for pong/error.
Reject unrecognized status values.

For the tested installation, commands run on Ubuntu outside Docker:

```bash
python -m serial.tools.list_ports -v
python board_uart/board_test.py --port /dev/ttyUSB1 --ping-only
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

The port path is installation-dependent. Close Programmer/other serial
clients before testing. SRAM programming is lost on power removal; reload
the bitstream as needed. The interface has no command to load weights, query
a model identifier, report hardware cycles, or persist configuration.

## 11. Initialization files and compatibility

Run host core compilation/simulation from the project root because the
original core uses relative `model/...` paths. `board_uart/prepare_gowin.py`
generates a separate core source with absolute Docker paths for the model
header and `.hex` files. Keep only one core module in the Gowin project.

Do not clear whole RAM arrays in reset loops; doing so can prevent BSRAM
inference. Revalidate ROM packing, signed arithmetic and accumulator bounds
when changing the model. Changing a header/weight file on disk does not alter
the FPGA until the design is rebuilt and reprogrammed.

Host and FPGA must use matching model exports. There is no protocol model
hash or negotiation. Changes to dimensions, pinout, clock, baud, payload
layout, scaling, or score ordering require coordinated updates and rerunning
simulation and board comparisons.