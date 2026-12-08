# TangINT8: INT8 Neural Inference on Tang Primer 25K

A working FPGA handwritten-digit classifier: **784 → 64 → 10**, with eight parallel INT8 multiply-accumulate lanes, INT32 accumulators, and on-chip weight storage. A Python client sends quantized MNIST images through the dock's USB-C UART and checks the FPGA's scores against an exact integer reference.

**Status as of 8 December 2026:** core and UART simulation passed; the board design completed Gowin place-and-route with no setup/hold violations at 50 MHz; SRAM programming succeeded; all ten scores and the prediction matched Python for all 32 tested board inputs.

This README covers the original **INT8 MLP v0.1** files plus the **UART add-on v0.2**. It replaces the original root README. Earlier `VALIDATION.md` files describe their release-time status; the board results below supersede their statements that hardware testing had not yet occurred. A drawing interface is not included in this version.

## 1. Verified results

| Check | Result | Scope |
|---|---|---|
| Core simulation | 40 inputs, hidden activations and logits bit-exact | Includes 32 MNIST images and arithmetic stress inputs |
| UART simulation | Passed at 8 and 434 clocks per bit | Includes packet failures and reset recovery |
| Board comparison | 32/32 inferences matched Python | All 320 output scores and all predictions |
| Classification on board sample | 31/32 correct labels | Small sample, not full-dataset accuracy |
| Operating clock | 50 MHz / 20 ns | Confirmed in timing report |
| Setup / hold violated endpoints | 0 / 0 | Routed board design |
| Total negative slack | 0 ns setup and hold | Routed board design |
| Reported maximum frequency | 68.674 MHz | Timing estimate; board still runs at 50 MHz |
| Observed UART round trip | 81.7–83.0 ms per image | Includes transport and host overhead |
| Core-only simulated latency | 12,891 cycles | Approximately 257.82 µs at 50 MHz; not directly measured on hardware |

Sample index 08 produced digit 6 for a label of 5. Its scores matched Python exactly: this is a model classification error, not a hardware arithmetic mismatch.

The supplied `model/metrics.json` records **96.75% floating-point** and **96.74% INT8** accuracy on 10,000 MNIST test images after five training epochs. Those are recorded software evaluation results, separate from the 32-image physical-board test.

### Resource usage recorded before adding UART

The original **core-only** synthesis used 1,375 logic resources (1,076 LUTs + 299 ALUs), 880 registers, 43/56 BSRAM blocks, and nine `MULT12X12` primitives. No latches were reported. These figures are not the utilization of the final UART top; use its own synthesis/place-and-route reports for that.

## 2. Hardware and development setup

- Sipeed Tang Primer 25K core revision **52300**, Dock **60033**.
- GW5A-25A family, MG121N package; use the exact device/speed selection matching the board. Programmer identified `GW5A-25A (0x0001281B)` in this session.
- Ubuntu host with Python 3.12, NumPy, PySerial and Icarus Verilog.
- Gowin Educational EDA in Docker; supplied Compose configuration selects **V1.9.11.03**.
- One data-capable USB-C cable connected to the dock's **USB-Debugger** port for programming, power, and UART.
- No external UART adapter, external RAM, or RISC-V CPU required.

| Location | Project path |
|---|---|
| Ubuntu host | `~/gowin-projects/int8_mlp` |
| Inside Docker | `/home/gowin/projects/int8_mlp` |

The existing Compose mount is `${HOME}/gowin-projects:/home/gowin/projects:rw`. Python and simulation run on the host; Gowin runs inside Docker. The serial client also runs on the host, so no additional Compose serial-port mapping is required.

## 3. Files

| Path | Purpose |
|---|---|
| `python/train.py` | NumPy training, calibration, quantization and model export |
| `python/reference.py` | Exact integer inference, input quantization and ROM packing |
| `python/demo.py` | Python-only demo using included samples |
| `python/verify.py` | Core RTL verification against Python |
| `rtl/mlp_core.sv` | Original simulation-friendly eight-lane core |
| `sim/tb_mlp.sv` | Core testbench |
| `model/model.npz` | Quantized weights, biases and hidden-layer shift |
| `model/samples.npz` | 32 quantized sample inputs and labels |
| `model/w1.hex`, `model/w2.hex` | Packed weight ROMs |
| `model/b1.hex`, `model/b2.hex` | Bias initialization |
| `model/config.vh` | Exported `HIDDEN_SHIFT` macro |
| `model/metrics.json` | Recorded model accuracy and quantization scales |
| `docs/INTERFACE.md` | Core port, scheduling and arithmetic contract |
| `board_uart/rtl/mlp_uart_top.sv` | Board reset, request parser, core integration and response buffering |
| `board_uart/rtl/uart_8n1.sv` | UART RX/TX |
| `board_uart/constraints/primer25k.cst` | Physical pin constraints |
| `board_uart/constraints/primer25k.sdc` | 50 MHz timing constraints |
| `board_uart/prepare_gowin.py` | Generates core copy with absolute Docker model paths |
| `board_uart/generated/mlp_core.sv` | Generated synthesis source; created by the setup script |
| `board_uart/verify_uart.py` | Runs serial-level integration tests |
| `board_uart/sim/tb_uart.sv` | UART integration testbench |
| `board_uart/board_test.py` | Host ping and bit-exact physical-board comparison |
| `board_uart/README.md` | Original add-on integration notes |
| `gowin/` | Locally created Gowin project and build outputs; not supplied in the original archives |

## 4. Ubuntu setup and simulation

Keep the original project contents and `board_uart/` in the same project root. The original ZIP extracts a folder named `tang_int8_mlp`; rename or move that folder to `~/gowin-projects/int8_mlp` when setting up a new workspace. The add-on ZIP adds `board_uart/` underneath that root.

```bash
sudo apt update
sudo apt install python3-venv python3-pip iverilog unzip

cd ~/gowin-projects/int8_mlp
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python -m pip install -r board_uart/requirements.txt

python python/demo.py
python python/verify.py
python board_uart/verify_uart.py
```

Expected core result:

```text
PASS: 40 images, all hidden activations and logits bit-exact; reset, busy and repeated starts checked. Last inference: 12891 cycles.
```

Expected UART results include:

```text
PASS: UART CPB=8: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
PASS: UART CPB=434: ping, 3 bit-exact inferences, bad checksum, timeout, framing error, unknown command, reset recovery
PASS: UART wrapper at accelerated and production baud divisors.
```

The second UART test takes longer because it simulates the production bit divider. `$finish called ...` is a normal testbench exit, not an error. Included weights and samples allow testing without retraining or downloading MNIST after dependencies are installed.

## 5. Gowin project setup

Generate the Docker-compatible core source:

```bash
cd ~/gowin-projects/int8_mlp
source .venv/bin/activate
python board_uart/prepare_gowin.py
```

The default container root is `/home/gowin/projects/int8_mlp`. Override it with `--container-root /your/container/path` if the mount differs. Keep `rtl/mlp_core.sv` unchanged with its relative `model/...` paths for host simulation.

From the directory containing your existing Compose file:

```bash
docker compose up ide
```

In your Gowin project, add these files from `/home/gowin/projects/int8_mlp/`:

```text
board_uart/generated/mlp_core.sv
board_uart/rtl/uart_8n1.sv
board_uart/rtl/mlp_uart_top.sv
board_uart/constraints/primer25k.cst
board_uart/constraints/primer25k.sdc
```

- Set the top module to **`mlp_uart_top`**.
- Keep only one `mlp_core.sv` project entry. Remove the earlier `gowin/src/mlp_core.sv` entry when switching to the generated source.
- Do not add either testbench to the synthesis project.
- Do not add `config.vh` as a separate compilation source; the core includes the model's header directly.
- Prefer referencing files in place. If Gowin copies sources into `gowin/src`, keep those copies synchronized with any later edits.
- Remove conflicting older CST/SDC entries.

### Required dual-purpose pin options

Under **Project → Configuration → Dual-Purpose Pin**:

| Option | Setting |
|---|---|
| Use CPU as regular IO | Enabled |
| Use SSPI as regular IO | Enabled |
| Use JTAG as regular IO | Disabled |

These settings resolved the observed `PR2017` / `PR2028` clock-pin placement failure. E2 is the correct oscillator pin; do not move the clock to a different pin to bypass that error.

### Board pins

| Signal | FPGA ball | Function |
|---|---|---|
| `clk` | E2 | 50 MHz core oscillator |
| `reset_btn` | H11 | S1, active high, pulldown |
| `uart_rx` | B3 | Debugger TX → FPGA RX |
| `uart_tx` | C3 | FPGA TX → debugger RX |

All four ports use LVCMOS33. The debugger's separate 26 MHz crystal is not the FPGA clock. UART RX and the reset button are synchronized. Startup reset is held for 65,536 clock cycles; S1 resets/aborts the current transaction.

Run **Synthesize**, then **Place & Route**. Check `gowin/impl/pnr/gowin.tr.html`: the clock must be `clk_50m`, period 20 ns, with no setup or hold violations. Merely generating a bitstream does not establish timing success. The supplied SDC excludes raw asynchronous UART/reset input paths and the asynchronous UART output; internal compute and synchronizer-stage paths remain timed.

## 6. USB debugger access on Ubuntu and Docker

The working board enumerated as `0403:6010`, with two debugger interfaces. Ubuntu initially attached `ftdi_sio` to both. Gowin could list the cables but could not open either, reporting:

```text
Cable failed to open via the channel.
No Gowin devices found!
```

### Diagnosis

Run on the Ubuntu host:

```bash
lsusb -d 0403:6010
lsusb -t
```

For the bus/device reported by `lsusb`, inspect permissions and any process holding it. The values below were observed in this session; update them after reconnection:

```bash
sudo fuser -v /dev/bus/usb/001/018
```

From the Compose directory, while the container is running:

```bash
docker compose exec ide sh -lc 'id; ls -l /dev/bus/usb/001/018'
```

If the IDE container has exited, use a temporary shell instead:

```bash
docker compose run --rm --entrypoint sh ide -lc \
  'id; ls -l /dev/bus/usb/001/018'
```

The verified configuration had `gowin` in group `plugdev` and a group-writable USB node. No USB permission change was necessary.

### Fix used successfully: release interface 0 from the serial driver

Close Programmer and other applications accessing the debugger. Run on the **host**, not inside Docker:

```bash
# ONLY for the observed topology: bus 1, port 3, interface 0.
printf '%s' '1-3:1.0' | sudo tee /sys/bus/usb/drivers/ftdi_sio/unbind
```

`1-3:1.0` is a USB topology/interface identifier, not the USB device number `018`. Confirm it from the current topology before using it. A different port or hub changes this identifier. Interface 1 remains bound for UART.

Reopen Programmer, query cables again, select **`USB Debugger A/0/0/null`** for this verified setup, then scan and program. Cable labels can vary across firmware or installations. The session successfully programmed after this targeted unbind.

Unplugging/reconnecting can reattach the kernel driver. To explicitly undo the unbind after closing Programmer:

```bash
printf '%s' '1-3:1.0' | sudo tee /sys/bus/usb/drivers/ftdi_sio/bind
```

This targets only the affected interface; unloading `ftdi_sio` globally is unnecessary for this setup.

## 7. Program the FPGA

1. Connect the dock's USB-C debugger port.
2. In Gowin, open **Program Device** and select the working JTAG cable.
3. Scan/detect the FPGA.
4. Choose **SRAM Program** and the newly generated `.fs` file under `/home/gowin/projects/int8_mlp/gowin/impl/pnr/`.
5. Program and wait for success.
6. Close Programmer and keep the board powered for UART testing.

SRAM programming is temporary. After power removal or reconfiguration, load the MLP bitstream again. Persistent external-flash programming has not been validated in this workflow.

## 8. Run the physical-board test

On the Ubuntu host:

```bash
cd ~/gowin-projects/int8_mlp
source .venv/bin/activate
python -m serial.tools.list_ports -v
```

The working UART port in this session was `/dev/ttyUSB1`; verify yours rather than assuming that number is permanent. A stable `/dev/serial/by-id/...` path can also be supplied to `--port`.

```bash
python board_uart/board_test.py --port /dev/ttyUSB1 --ping-only
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

Verified output:

```text
PASS: USB-C UART ping
00: prediction=7, label=7, all 10 scores exact; round trip 82.4 ms
...
08: prediction=6, label=5, all 10 scores exact; round trip 81.8 ms
...
PASS: 32 board inferences match Python exactly.
Round-trip time includes UART and host overhead; it is not core compute latency.
```

`--count` accepts 1–32. The client compares the ten signed scores and argmax against the current `model/model.npz`. If that model differs from the weights programmed into the FPGA, exact comparison will fail.

## 9. Network arithmetic and storage

Each neuron computes `acc = bias + sum(input[i] * weight[i])`. Inputs/weights are signed INT8, products signed INT16, and biases/accumulators signed INT32. Eight lanes calculate eight neurons in parallel and are reused across both layers.

| Stage | Operation |
|---|---|
| Input | 28×28 grayscale image, flattened row-major |
| Input quantization | `min(127, round_half_up(pixel * 128 / 255))` for uint8 pixels |
| Layer 1 | 784 inputs → 64 accumulators |
| Hidden activation | ReLU, rounded right shift, saturation to 0–127 |
| Layer 2 | 64 inputs → 10 INT32 scores |
| Prediction | Argmax; ties select the lowest index |

For the supplied model, `HIDDEN_SHIFT=11`. Hidden quantization is:

```text
h = min(127, (max(acc, 0) + 2^(HIDDEN_SHIFT - 1)) >> HIDDEN_SHIFT)
```

All final scores share a scale. They are raw logits, not probabilities; no softmax is needed to select the largest. Weight ROM words pack eight weights into 64 bits, lane 0 in the low byte. The core uses separate FETCH/MAC cycles and on-chip ROM/RAM. See `docs/INTERFACE.md` for detailed scheduling and bounds.

## 10. UART protocol

**115200 baud, 8 data bits, no parity, one stop bit; no flow control.** At 50 MHz, the divider is 434 clocks per bit. Submit one request at a time and wait for its complete reply; input during compute/response transmission is discarded.

### Requests

`A5 5A command [payload] checksum`

| Command | Payload | Total bytes |
|---|---|---:|
| `00` — ping | None | 4 |
| `01` — infer | 784 quantized INT8 bytes | 788 |

Checksum is the low eight bits of the sum of command and payload bytes, treating each byte as unsigned. Included samples are already quantized; do not send raw uint8 0–255 pixels directly.

### Responses

`5A A5 status [payload] checksum`

| Status | Payload | Total bytes |
|---|---|---:|
| `00` — pong | None | 4 |
| `01` — inference | Prediction byte + ten little-endian signed INT32 scores | 45 |
| `E1` — bad request checksum | None | 4 |
| `E2` — receive timeout or framing error | None | 4 |
| `E3` — unknown command | None | 4 |

Response checksum covers status and payload. The receive interbyte timeout is 0.5 s. Invalid/incomplete requests do not launch inference. Reset discards an in-flight transaction. The checksum is additive, not a CRC, and does not detect every possible corruption.

An inference request plus response carries 833 UART bytes, approximately **72.3 ms of serial wire time** at 115200 baud with 8N1 framing. This explains why end-to-end latency is much greater than the calculated 258 µs core time. Host/USB overhead accounts for additional time; no direct hardware cycle counter is included.

## 11. Retraining

```bash
python python/train.py --epochs 5
python python/verify.py
python board_uart/verify_uart.py
python board_uart/prepare_gowin.py
```

Training uses NumPy on the CPU and downloads/caches MNIST on first use. It replaces model exports. Rebuild synthesis and place-and-route, check timing, reprogram the FPGA, then rerun the board comparison. Updating Python model files alone does not update the FPGA's initialized ROMs.

## 12. Troubleshooting

| Symptom | Action |
|---|---|
| Cannot open `model/config.vh`; undefined `HIDDEN_SHIFT` | Run `prepare_gowin.py`; use its generated core and correct container root |
| Duplicate `mlp_core` | Keep one synthesis source entry; remove the original/older copied entry |
| `PR2017` / `PR2028` on `clk` | Enable CPU and SSPI regular-I/O options; retain E2 |
| Programmer cable listed but cannot open | Check USB permissions, process ownership, and kernel-driver binding as above |
| `docker compose exec`: service not running | Start the service or use the temporary shell command above |
| Serial permission denied | Inspect port group; if it is `dialout`, add your user with `sudo usermod -aG dialout "$USER"`, then log out/in |
| Ping timeout | Check correct UART port, current MLP bitstream, power, and that no other serial program is open |
| Garbled response | Check 115200 baud and the programmed design; older debugger firmware has documented UART issues |
| Exact-score mismatch | Ensure Python model and FPGA ROM exports are the same version |
| Wrong digit but scores match | Model/preprocessing issue, not arithmetic disagreement |
| Stops working after power cycle | Reprogram SRAM; persistent flash setup is not yet part of this workflow |

## 13. References

- [Sipeed Tang Primer 25K documentation](https://wiki.sipeed.com/hardware/en/tang/tang-primer-25k/primer-25k.html)
- [Core revision 52300 schematic](https://dl.sipeed.com/fileList/TANG/Primer_25K/02_Schematic/Tang_Primer_25K_52300_Schematic.pdf)
- [Dock 60033 schematic](https://dl.sipeed.com/fileList/TANG/Primer_25K/02_Schematic/Tang_Primer_25K_Dock_60033_Schematic.pdf)
- [Sipeed official examples](https://github.com/sipeed/TangPrimer-25K-example)
- [Gowin Programmer user guide](https://cdn.gowinsemi.com.cn/SUG502E.pdf)
- [FTDI Linux driver installation guide](https://ftdichip.com/Support/Documents/AppNotes/AN_220_FTDI_Drivers_Installation_Guide_for_Linux.pdf)

Board results above come from the successful local build and UART test logs recorded on 8 December 2026. They establish the tested configuration and inputs; they do not imply exhaustive hardware verification or measured standalone peak throughput.