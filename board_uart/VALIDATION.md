# UART Add-on v0.2 — Validation Record

Updated **8 December 2026**. Applies to the original 784 → 64 → 10 INT8 MLP
with the `board_uart` v0.2 interface and supplied trained model.

**Outcome:** UART simulation passed, the complete board design passed routed
timing at 50 MHz, SRAM programming succeeded, and all ten output scores and
the prediction matched Python on all 32 tested physical-board inputs.

This replaces the add-on's earlier simulation-only validation record.
Hardware findings below are based on the user's supplied Gowin logs,
timing-report screenshot, programming confirmation, and UART test output.
The FPGA was operated on the user's Ubuntu machine, not in the assistant's
execution environment.

## 1. Tested configuration

| Item | Configuration |
|---|---|
| FPGA board | Tang Primer 25K core revision 52300, Dock 60033 |
| FPGA family identified by Programmer | GW5A-25A, ID `0x0001281B` |
| Host | Ubuntu; Python 3.12 virtual environment |
| Gowin environment | Educational EDA in Docker; supplied Compose selects V1.9.11.03 |
| Top module | `mlp_uart_top` |
| Clock | 50 MHz oscillator on E2 |
| Reset | S1 on H11, active high; synchronized and stretched |
| UART pins | FPGA RX B3, FPGA TX C3 |
| Connection | Dock programming USB-C port, onboard debugger |
| Serial format | 115200 baud, 8N1, no flow control |
| UART divider | 434 FPGA clocks per bit |
| Working host serial port | `/dev/ttyUSB1` in the recorded session |
| Programming mode | SRAM Program |
| Model | Original v0.1 quantized weights; hidden shift 11 |

Device paths and USB topology are session-specific. No source commit or
bitstream hash was captured in the supplied hardware logs; this record
identifies the tested files/configuration but is not a cryptographically
pinned build manifest.

## 2. UART RTL simulation — passed

The original add-on verification was executed with Icarus Verilog 12.0.
The user subsequently reran the same tests successfully on Ubuntu; their
simulator version was not included in the supplied output.

The real `mlp_core`, UART receiver/transmitter, and board wrapper were compiled
together. Bit-level serial tests ran at **8** and **434** clocks per UART bit.
At each divider, three full inferences used two distinct bundled MNIST images,
including one repeated after reset. Every prediction and all ten scores were
compared against the NumPy integer reference.

Checks completed at both dividers:

- Ping request and response.
- UART start/stop bits, packet headers, and response checksums.
- Repeated complete inference requests and exact score/prediction comparison.
- Corrupted request checksum rejected without starting inference.
- Incomplete-packet timeout without starting inference.
- Invalid UART stop bit and recovery.
- Unknown-command error response and recovery.
- Reset during partial image reception, followed by a fresh successful request.
- Inference-start count, guarding against unexpected inference launches.

Observed output from the user's run:

```text
PASS: UART CPB=8: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
board_uart/sim/tb_uart.sv:108: $finish called at 6174390000 (1ps)
PASS: UART CPB=434: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
board_uart/sim/tb_uart.sv:108: $finish called at 292719030000 (1ps)
PASS: UART wrapper at accelerated and production baud divisors.
```

`$finish` is a normal simulation termination. Reset-hold and receive-timeout
parameters are shortened in the testbench. CPB=434 tests the production UART
divider, not electrical noise, oscillator jitter, metastability, or USB firmware.

The earlier **core-only** test also passed 40 inputs, comparing hidden
activations and output scores against Python. That broader arithmetic test
is documented in the parent project's validation record; it is separate from
the UART integration and physical-board test counts.

## 3. Host-client checks — passed

Before delivery, the Python UART client was checked with an in-memory serial
port for:

- Ping encoding and 788-byte inference-request length.
- Request and response checksum handling.
- Reads returning partial chunks.
- Signed little-endian INT32 decoding, including INT32 extremes.
- Rejection of corrupted response checksums and FPGA error statuses.

Python files passed `py_compile`, and `prepare_gowin.py` successfully generated
a synthesis copy of the core with absolute Docker model paths.

These are software-level checks. The successful physical UART test below
additionally exercises the client against the actual FPGA and debugger.

## 4. Gowin implementation and timing — passed

The user completed synthesis, placement, routing, timing analysis, and
bitstream generation for the UART board top.

Under **Project → Configuration → Dual-Purpose Pin**, enabling **Use CPU as
regular IO** and **Use SSPI as regular IO** resolved the E2 clock placement
failure (`PR2017` / `PR2028`). JTAG was retained for programming.

The supplied timing-report screenshot records:

| Report field | Value |
|---|---:|
| Clock name | `clk_50m` |
| Clock period | 20.000 ns |
| Clock frequency | 50.000 MHz |
| Paths analyzed | 3,665 |
| Endpoints analyzed | 4,905 |
| Failing endpoints | 0 |
| Setup-violated endpoints | 0 |
| Hold-violated endpoints | 0 |
| Setup total negative slack | 0.000 ns |
| Hold total negative slack | 0.000 ns |
| Actual Fmax reported by STA | 68.674 MHz |
| Logic level in Fmax summary | 9 |

The design operates at **50 MHz**. The 68.674 MHz figure is a static-timing
estimate, not an experimentally tested operating frequency. Exact worst
positive setup/hold slack was not shown in the supplied summary and is not
invented here.

The supplied SDC defines the 50 MHz clock and intentionally excludes the raw
asynchronous UART/reset input paths and UART output path. Internal compute
and synchronizer-stage paths remain timed. The screenshot establishes zero
violations in the reported analysis; a separate full unconstrained-path
report was not supplied.

### Resource-report scope

The earlier screenshot showing 43/56 BSRAM blocks, 1,375 logic resources,
880 registers, and nine `MULT12X12` primitives was for **`mlp_core` alone**.
It must not be presented as the final UART wrapper's utilization. The complete
design routed successfully, but its final numerical utilization table was
not supplied in this session.

## 5. Programmer access and SRAM loading — succeeded

Ubuntu enumerated the debugger as USB `0403:6010`. Both interfaces initially
had `ftdi_sio` bound, and Gowin failed before JTAG device access with:

```text
Cable failed to open via the channel.
No Gowin devices found!
```

The container's `gowin` user belonged to `plugdev`, the USB node was writable
by that group, and `fuser` showed no userspace holder. After targeted unbinding
of interface 0 from `ftdi_sio`, the user confirmed successful programming.
The recorded JTAG cable selection was `USB Debugger A/0/0/null`; interface 1
remained available for the UART test.

The interface identifier used was `1-3:1.0`. It is a host USB topology value,
not a universal board identifier. See `README.md` for diagnosis and commands;
recheck topology before repeating them.

The user confirmed programming success, then demonstrated the functioning
MLP through UART. A detailed successful Programmer transcript was not supplied.
The test used SRAM configuration; persistent external-flash programming is
not validated here.

## 6. Physical-board inference — passed

Command executed on Ubuntu:

```bash
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

The client first received a valid ping response, then sent all 32 bundled
quantized images. It compared each returned prediction and every signed INT32
score against the local integer reference. It also checked the response
framing and additive checksum.

**Result: 32/32 exact prediction matches and 320/320 exact score matches.**

| Sample | FPGA prediction | MNIST label | All ten scores match Python | Round trip (ms) |
|---:|---:|---:|:---:|---:|
| 00 | 7 | 7 | Yes | 82.4 |
| 01 | 2 | 2 | Yes | 82.7 |
| 02 | 1 | 1 | Yes | 81.9 |
| 03 | 0 | 0 | Yes | 82.8 |
| 04 | 4 | 4 | Yes | 82.7 |
| 05 | 1 | 1 | Yes | 81.8 |
| 06 | 4 | 4 | Yes | 81.9 |
| 07 | 9 | 9 | Yes | 81.9 |
| 08 | 6 | 5 | Yes | 81.8 |
| 09 | 9 | 9 | Yes | 81.8 |
| 10 | 0 | 0 | Yes | 81.9 |
| 11 | 6 | 6 | Yes | 82.7 |
| 12 | 9 | 9 | Yes | 81.7 |
| 13 | 0 | 0 | Yes | 82.1 |
| 14 | 1 | 1 | Yes | 82.8 |
| 15 | 5 | 5 | Yes | 82.8 |
| 16 | 9 | 9 | Yes | 82.6 |
| 17 | 7 | 7 | Yes | 81.9 |
| 18 | 3 | 3 | Yes | 81.9 |
| 19 | 4 | 4 | Yes | 82.7 |
| 20 | 9 | 9 | Yes | 81.7 |
| 21 | 6 | 6 | Yes | 82.0 |
| 22 | 6 | 6 | Yes | 82.7 |
| 23 | 5 | 5 | Yes | 81.9 |
| 24 | 4 | 4 | Yes | 83.0 |
| 25 | 0 | 0 | Yes | 82.5 |
| 26 | 7 | 7 | Yes | 81.9 |
| 27 | 4 | 4 | Yes | 82.8 |
| 28 | 0 | 0 | Yes | 81.9 |
| 29 | 1 | 1 | Yes | 82.8 |
| 30 | 3 | 3 | Yes | 81.9 |
| 31 | 1 | 1 | Yes | 82.8 |

Final output:

```text
PASS: 32 board inferences match Python exactly.
Round-trip time includes UART and host overhead; it is not core compute latency.
```

Sample 08 is a **classification error shared with the Python model**: digit
5 was classified as 6. It is not an FPGA arithmetic error. Label accuracy
on this sample is 31/32 (96.875%); this is not a full MNIST test-set estimate.
The supplied model's separate recorded software INT8 test accuracy is 96.74%
on 10,000 MNIST test images, as stored in `model/metrics.json`.

## 7. Measured versus calculated performance

| Quantity | Value | Evidence type |
|---|---:|---|
| Observed end-to-end time | 81.7–83.0 ms/image | Host timing during the 32 board requests |
| Core latency | 12,891 cycles | Core RTL simulation |
| Core time at 50 MHz | 257.82 µs | Calculation: cycles / clock frequency |
| Request + response | 788 + 45 = 833 bytes | Implemented protocol |
| Ideal UART wire time | Approximately 72.31 ms | 833 × 10 / 115200, using 8N1 framing |

The calculation explains the transport-dominated round trip. It does not
measure standalone hardware inference latency or sustained peak throughput.
The host timing includes transfer and software/USB overhead; the client's
initial connection wait and ping precede the per-image timing interval.

## 8. Remaining validation boundaries

Not established by the tests above:

- Exhaustive correctness over all possible signed input vectors.
- All 10,000 MNIST test images executed on the physical board.
- Malformed-packet fault injection, reset-abort, or disconnect/reconnect
  stress testing on hardware; these packet/reset cases were tested in RTL
  simulation as described above.
- Long-duration stability, electrical noise tolerance, or arbitrary clock
  mismatch beyond the tested digital timing.
- Direct hardware measurement of compute cycles, sustained maximum
  throughput, or operation at the reported 68.674 MHz Fmax.
- Accuracy on arbitrary user handwriting or camera inputs.
- Persistent external-flash boot and power-cycle recovery of this bitstream.
- Final UART-top numerical resource utilization or measured electrical power.

No RTL/protocol change is introduced by this documentation update.

## 9. Revalidation after changes

From the project root with the virtual environment activated:

```bash
python python/verify.py
python board_uart/verify_uart.py
python board_uart/prepare_gowin.py
```

Rebuild synthesis and place-and-route, inspect timing, and program the newly
generated bitstream. Then run:

```bash
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

Use the current UART device path and ensure host model exports match the
weights programmed into the FPGA. Re-run the relevant validation whenever
RTL, quantization, ROM contents, clocking, pin constraints, or transport
parameters change.