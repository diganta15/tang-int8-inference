# Tang Primer 25K INT8 MLP — Project Validation

**Updated: 8 December 2026**  
**Scope: original INT8 MLP v0.1 plus USB-C UART add-on v0.2.**

The complete project has progressed from software and RTL verification to
successful physical-board operation. All ten output scores and the prediction
matched the Python integer reference for all 32 images tested on the FPGA.

This is the main project validation record. UART-specific tests and the full
32-image result table are documented in [board_uart/VALIDATION.md](board_uart/VALIDATION.md).
Setup and reproduction instructions are in [README.md](README.md).

## 1. Evidence and scope

| Evidence | Origin |
|---|---|
| Model training and full-dataset accuracy | Original v0.1 validation record and `model/metrics.json` |
| Core simulation | Original release validation and user's successful rerun |
| UART simulation and host-client checks | Add-on validation and user's successful UART simulation rerun |
| Core synthesis utilization | User-supplied Gowin resource-report screenshot |
| Complete design implementation/timing | User-supplied place-and-route log and timing-report screenshot |
| Programming | User's confirmation of successful SRAM programming |
| Physical inference | User-supplied 32-image UART test output |

Hardware tests were performed on the user's Ubuntu workstation and board.
Documentation updates did not rerun training or independently operate that
physical board. No source commit or bitstream hash was captured in the supplied
hardware evidence; these results identify the tested configuration, not an
immutable build manifest.

## 2. Model training and quantization — completed

The original release records:

- Architecture: **784 inputs → 64 hidden neurons with ReLU → 10 outputs**.
- Training: five epochs over all 60,000 MNIST training images, using NumPy
  CPU Adam and seed 25.
- Evaluation: all 10,000 MNIST test images.
- Floating-point accuracy: **96.75%**.
- INT8 accuracy: **96.74%**, corresponding to 9,674 correct predictions.
- Calibration used training data only.
- Symmetric power-of-two weight scales; zero point zero.
- Signed INT8 inputs/weights, signed INT16 products, signed INT32 biases
  and accumulators.
- Hidden requantization: ReLU, rounded shift, then saturation to 0–127.
- Final outputs remain signed INT32 logits sharing a common scale; prediction
  is argmax, with ties selecting the lowest index.

Recorded values in `model/metrics.json`:

| Parameter | Value |
|---|---:|
| Input scale | 1/128 |
| Layer 1 weight scale | 1/128 |
| Hidden activation scale | 1/8 |
| Layer 2 weight scale | 1/128 |
| Hidden shift | 11 |

These accuracy results come from software evaluation, not a 10,000-image
physical-board test. They do not establish accuracy on arbitrary handwritten
or camera images outside MNIST.

## 3. Core RTL simulation — passed

The original release used Icarus Verilog 11.0 to compile the core and testbench.
The user subsequently reran the core test successfully on Ubuntu; the supplied
terminal output did not include their simulator version.

The full network matched the integer reference on **40 inputs**:

- 32 included MNIST images.
- All-zero input.
- All +127 input.
- All −128 input.
- Five seeded random signed input vectors.

Compared **2,560 hidden activations, 400 INT32 output scores, and 40 predictions**.
Negative pixels were arithmetic stress tests, not meaningful MNIST images.

Additional checks recorded for v0.1:

- Reset during an in-flight inference.
- Ignoring input writes and start commands while busy.
- Repeated inference, score ordering, and one-cycle done/valid behavior.
- Hidden quantizer negative/extreme inputs, rounding threshold and saturation.
- Byte-exact ROM packing and conservative INT32 bounds for every neuron.
- Independent scalar-Python checks of two full-network cases.

Observed output:

```text
PASS: 40 images, all hidden activations and logits bit-exact; reset, busy and repeated starts checked. Last inference: 12891 cycles.
```

The baseline reuses eight MAC lanes across layers and uses separate FETCH
and MAC cycles. The 12,891-cycle count excludes serial input transfer.

## 4. UART RTL and host-client verification — passed

The add-on was verified with Icarus Verilog 12.0, compiling the real core,
UART RX/TX, and board wrapper together. The user also reran the UART suite
successfully on Ubuntu.

Bit-level UART tests ran at **8** and **434** clocks per bit. Each divider
completed three full inferences using two distinct sample images, with one
repeated after reset. All predictions and ten scores per inference matched
Python.

The tests covered:

- Ping, start/stop bits, request/response headers, and response checksums.
- Repeated inference requests.
- Bad request checksum without inference launch.
- Incomplete-frame timeout without inference launch.
- Invalid stop bit and recovery.
- Unknown command and recovery.
- Reset during partial image reception followed by a valid request.
- Checks for unexpected inference starts.

Observed output:

```text
PASS: UART CPB=8: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
PASS: UART CPB=434: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
PASS: UART wrapper at accelerated and production baud divisors.
```

The testbench shortens reset-hold and packet-timeout durations. CPB=434 is
the production divider. Simulation does not model USB firmware, electrical
noise, jitter, or metastability.

Host-client tests used an in-memory port to check packet length/encoding,
checksums, partial reads, signed little-endian score decoding including INT32
extremes, and error rejection. Python files passed `py_compile`; the Gowin
path-generation script ran successfully.

## 5. Core synthesis resources — recorded

The user's resource screenshot for **`mlp_core` alone** reported:

| Resource | Usage |
|---|---:|
| Logic | 1,375 / 23,040, approximately 6% |
| LUTs | 1,076 |
| ALUs | 299 |
| Registers | 880 / 23,280, approximately 4% |
| Latches | 0 |
| BSRAM | 43 / 56, approximately 77% |
| BSRAM breakdown | 42 pROM + 1 SDPB |
| Multiplier primitives | 9 × `MULT12X12` |

The mapping shows dedicated ROM/block-memory and multiplier primitives.
Eight MAC lanes are specified in the RTL; the extra reported multiplier was
not traced through the netlist, so no definitive explanation is claimed.

**These counts are not the final UART-top utilization.** The full design
routed successfully, but a numerical resource table for that final build
was not supplied.

## 6. Complete board implementation and timing — passed

Tested hardware: Tang Primer 25K core revision **52300**, Dock **60033**.
The Programmer identified the FPGA family as `GW5A-25A`, ID `0x0001281B`.
Gowin Educational EDA ran in Docker; the provided Compose configuration
selects version V1.9.11.03.

The complete top was **`mlp_uart_top`**, using:

| Port | FPGA ball | Function |
|---|---|---|
| `clk` | E2 | 50 MHz oscillator |
| `reset_btn` | H11 | Active-high S1 button |
| `uart_rx` | B3 | Debugger TX to FPGA RX |
| `uart_tx` | C3 | FPGA TX to debugger RX |

Enabling **Use CPU as regular IO** and **Use SSPI as regular IO** resolved
clock placement errors PR2017/PR2028. JTAG remained available for programming.

Placement, routing, timing analysis, bitstream generation, and tool power
analysis completed. The supplied timing screenshot reports:

| Timing field | Value |
|---|---:|
| Clock | `clk_50m` |
| Period | 20.000 ns |
| Operating frequency | 50.000 MHz |
| Paths analyzed | 3,665 |
| Endpoints analyzed | 4,905 |
| Failing endpoints | 0 |
| Setup violations | 0 |
| Hold violations | 0 |
| Setup total negative slack | 0.000 ns |
| Hold total negative slack | 0.000 ns |
| Reported Fmax | 68.674 MHz |
| Logic level in Fmax summary | 9 |

The design runs at **50 MHz**. Fmax is a static-timing estimate, not a tested
higher operating frequency. Exact worst positive slack was not visible in
the supplied summary and is not asserted here.

The supplied SDC intentionally excludes raw asynchronous UART/reset input
paths and the UART output. Internal compute and synchronizer-stage paths
remain timed. The summary demonstrates no violations in the reported analysis;
a separate complete unconstrained-path report was not supplied.

Tool power analysis completion is not a measured electrical power result.

## 7. Programming and USB-C communication — succeeded

Ubuntu enumerated the onboard debugger as USB `0403:6010`. Both interfaces
were initially bound to `ftdi_sio`, and Gowin could list the cables but could
not open them. The container user had group write access to the USB node;
no permission change was required in this setup.

After releasing only interface 0 from `ftdi_sio`, the user confirmed successful
SRAM programming. The session used JTAG cable `USB Debugger A/0/0/null`; the
remaining UART interface was accessed as `/dev/ttyUSB1`.

The unbind identifier was `1-3:1.0`, specific to the observed USB topology.
See the README for the diagnostic procedure; do not reuse topology identifiers
without checking the current connection.

The subsequent UART ping and inference run establish that the programmed
system communicated over the dock's same USB-C cable. A detailed successful
Programmer transcript was not supplied, but programming success was explicitly
confirmed by the user and followed by the successful functional test.

Only SRAM loading was used. Persistent flash boot is not validated.

## 8. Physical-board inference — passed

Command run by the user:

```bash
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

Results:

| Check | Outcome |
|---|---|
| Initial UART ping | Passed |
| Output-score agreement | 320/320 signed INT32 scores matched Python exactly |
| Prediction agreement | 32/32 predictions matched Python |
| Correct MNIST labels | 31/32 |
| Round-trip range | 81.7–83.0 ms/image |

Representative output:

```text
PASS: USB-C UART ping
00: prediction=7, label=7, all 10 scores exact; round trip 82.4 ms
08: prediction=6, label=5, all 10 scores exact; round trip 81.8 ms
31: prediction=1, label=1, all 10 scores exact; round trip 82.8 ms
PASS: 32 board inferences match Python exactly.
Round-trip time includes UART and host overhead; it is not core compute latency.
```

The excerpt omits intermediate rows; all 32 passed. The full table is in
[board_uart/VALIDATION.md](board_uart/VALIDATION.md).

Sample 08 was misclassified by the model: the FPGA and Python both produced
6 for label 5. Hardware/software agreement is **100% on these inputs**;
sample label accuracy is **96.875%**. Neither result replaces the separate
full MNIST software accuracy evaluation.

Hidden activations were compared in simulation, not read back in this board
protocol. Hardware validation checked final scores and predictions.

## 9. Performance: observed versus calculated

| Quantity | Value | Basis |
|---|---:|---|
| Per-image end-to-end time | 81.7–83.0 ms | Host measurement during board requests |
| Core inference cycles | 12,891 | RTL simulation |
| Core time at 50 MHz | 257.82 µs | 12,891 / 50,000,000 |
| UART request size | 788 bytes | Header, command, 784 inputs, checksum |
| UART response size | 45 bytes | Header, status, prediction, ten scores, checksum |
| Ideal UART wire time | Approximately 72.31 ms | 833 bytes × 10 bits / 115200 baud |

UART transport dominates the observed round trip. USB and host processing
contribute additional overhead. The calculated 257.82 µs is not a direct
hardware latency measurement, and its reciprocal should not be presented
as measured sustained throughput. Initial client connection wait and ping
occur before the per-image timing interval.

## 10. Remaining validation boundaries

The current evidence does not establish:

- Exhaustive arithmetic correctness for all possible signed inputs.
- Full 10,000-image MNIST evaluation on the physical FPGA.
- Physical-board malformed-packet injection, reset-abort, disconnection,
  or long-duration stress tests; corresponding packet/reset checks above
  were performed in RTL simulation.
- Accuracy on arbitrary user drawings or camera images.
- Direct hardware cycle-count measurement or sustained maximum throughput.
- Operation at 68.674 MHz or another clock beyond the verified 50 MHz build.
- Final UART-top numerical utilization, measured power, or electrical margin.
- Persistent external-flash configuration and power-cycle boot of this design.

No drawing-interface implementation is included in this validation scope.
This documentation update changes no RTL, model weights, or packet protocol.

## 11. Reproduce and revalidate

On Ubuntu, from the project root:

```bash
source .venv/bin/activate
python python/verify.py
python board_uart/verify_uart.py
python board_uart/prepare_gowin.py
```

Rebuild synthesis/place-and-route in Gowin, check timing, and program the new
bitstream using the README's USB/JTAG procedure. Then run:

```bash
python -m serial.tools.list_ports -v
python board_uart/board_test.py --port /dev/ttyUSB1 --ping-only
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

Use the current serial device path. Host model exports must match the FPGA
ROM contents. Repeat relevant tests after changes to RTL, weights,
quantization, clocking, constraints, or transport parameters. Retain the
new build reports and test output for each revision.