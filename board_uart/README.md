# USB-C UART add-on v0.2 — Tang Primer 25K INT8 MLP

Updated 8 December 2026. Commands below run from the project root,
`~/gowin-projects/int8_mlp`, unless stated otherwise.

For core revision 52300 and Dock 60033, using the dock's programming USB-C
connector for both JTAG and UART. No external UART adapter or jumper wires.
This add-on keeps the existing 784 -> 64 -> 10 network and trained weights.

## Verified hardware status

The UART design has now been synthesized, routed, programmed into SRAM,
and tested on the physical board using the same USB-C cable as JTAG.

| Check | Recorded result |
|---|---|
| FPGA clock | 50 MHz / 20 ns |
| Setup / hold violations | 0 / 0 |
| Setup / hold total negative slack | 0 ns / 0 ns |
| Reported maximum frequency | 68.674 MHz, a timing estimate |
| USB-C UART ping | Passed |
| Physical-board comparison | 32/32 predictions and all 320 scores matched Python exactly |
| Digit-label accuracy on these samples | 31/32 |
| Measured round-trip time | 81.7–83.0 ms per image |

The board runs at **50 MHz**, not at the estimated maximum frequency.
Sample 08 predicted 6 for label 5, with scores identical to Python; this is
model misclassification, not a hardware mismatch. This small sample does
not measure full-dataset accuracy.

The core-only simulated latency is 12,891 cycles, equivalent to 257.82 µs
at 50 MHz. That compute time is calculated, not directly measured on the
board. The observed approximately 82 ms includes serial transfer and host
processing. The request plus response is 833 bytes, requiring about 72.3 ms
on the UART wire at 115200 baud with 8N1 framing.

The original core-only synthesis used 43/56 BSRAM blocks; do not label that
as the complete UART design's utilization. Inspect the final build's own
resource report for its counts.

## Install on Ubuntu

Extract this ZIP into `~/gowin-projects/int8_mlp`. It adds only `board_uart/`;
it does not replace your existing RTL, model, or Gowin project.

```bash
cd ~/gowin-projects/int8_mlp
source .venv/bin/activate
python -m pip install -r board_uart/requirements.txt
python board_uart/verify_uart.py
python board_uart/prepare_gowin.py
```

Verification takes longer than the core-only test because it simulates each
UART bit. It runs at divisors 8 and 434. The latter is the production divider:
50,000,000 / 434 = 115207.37 baud, about +0.0064% from 115200.
The simulation overrides reset/packet timeout durations to keep tests short.
The board defaults are 65,536 clock cycles of reset hold and 0.5 s interbyte
timeout. The recorded board build passed timing and the 32-input physical test;
recheck timing and board behavior after changing the RTL or model.

`prepare_gowin.py` creates a separate `board_uart/generated/mlp_core.sv`
with absolute Docker paths for the include and ROM initialization files.
It reads the original `rtl/mlp_core.sv`, leaving it intact for simulation.
If you use a different mounted directory, supply `--container-root /your/path`.
Rerun after changing the original core. Model weights remain shared.

## Update your existing Gowin project

Keep the device selection that already synthesized successfully.
Remove the OLD `gowin/src/mlp_core.sv` entry from the project (do not delete
files from disk). Remove the separately added `config.vh` entry too; the new
core includes the authoritative model/config.vh directly.

Add these five files from the mounted project, preferably without copying:

```
/home/gowin/projects/int8_mlp/board_uart/generated/mlp_core.sv
/home/gowin/projects/int8_mlp/board_uart/rtl/uart_8n1.sv
/home/gowin/projects/int8_mlp/board_uart/rtl/mlp_uart_top.sv
/home/gowin/projects/int8_mlp/board_uart/constraints/primer25k.cst
/home/gowin/projects/int8_mlp/board_uart/constraints/primer25k.sdc
```

Set top module to `mlp_uart_top`. Do not add any testbench. Keep only one
mlp_core module in the project. Remove older conflicting CST/SDC entries.

Run synthesis and place-and-route. Inspect the new resource report, 50 MHz
setup/hold results, and warnings. The current board build has four ports.
The SDC should report clk_50m at 20 ns; do not accept an unconstrained clock
as evidence of timing success. Raw asynchronous input paths and the UART
output are excluded intentionally; internal synchronizer-stage paths and
all compute paths remain timed. Do not waive internal timing failures.

### Required dual-purpose pin settings

Under **Project → Configuration → Dual-Purpose Pin**, set:

| Option | Setting |
|---|---|
| Use CPU as regular IO | Enabled |
| Use SSPI as regular IO | Enabled |
| Use JTAG as regular IO | Disabled |

These settings resolved the observed `PR2017` / `PR2028` placement errors:
`clk` was reserved as a dedicated CPU/SSPI pin. **Keep the clock on E2**;
changing its pin assignment is not the fix.

If Gowin copies added sources into `gowin/src`, subsequent edits to the
original files do not necessarily update those copies. Prefer references
in place or synchronize copied files before rebuilding.

After successful timing closure, load the resulting bitstream into SRAM
first using your usual Gowin Programmer connection. This add-on contains
source and constraints, NOT a prebuilt bitstream. Do not program an older
core-only bitstream. Flash persistence can be added after board verification.

## Verified schematic pin map

| Port | FPGA ball | Purpose |
|---|---|---|
| clk | E2 | Core's 50 MHz oscillator |
| reset_btn | H11 | S1, active high, pulldown enabled |
| uart_rx | B3 | BL616 TX -> FPGA RX |
| uart_tx | C3 | FPGA TX -> BL616 RX |

All use LVCMOS33. Reset is synchronized and stretched; a power-up counter
also holds the design in reset after configuration. Press S1 to abort and
reset a transaction. RX uses two synchronizer stages before start-bit detection.
Do not confuse the debugger's separate 26 MHz crystal with the FPGA clock.

Primary sources (checked 8 December 2026):
- Core schematic, page 3: https://dl.sipeed.com/fileList/TANG/Primer_25K/02_Schematic/Tang_Primer_25K_52300_Schematic.pdf
- Dock schematic, page 1 UART nets/buttons and page 2 debugger: https://dl.sipeed.com/fileList/TANG/Primer_25K/02_Schematic/Tang_Primer_25K_Dock_60033_Schematic.pdf
- Board/debugger notes: https://wiki.sipeed.com/hardware/en/tang/tang-primer-25k/primer-25k.html

## Docker and USB programming: verified workaround

The existing Docker setup mounts:

| Ubuntu host | Inside Docker |
|---|---|
| `~/gowin-projects` | `/home/gowin/projects` |
| `/dev/bus/usb` | `/dev/bus/usb` |

Run `docker compose up ide` from the directory containing the Compose file.
The container's `gowin` user had `plugdev` membership and write permission
on the USB node in the working setup. Changing permissions was unnecessary.

### If Programmer reports “Cable failed to open via the channel”

Both `USB Debugger A/0/0/null` and `A/1/0/null` initially failed to open.
Ubuntu had attached `ftdi_sio` to both interfaces. Releasing interface 0
allowed JTAG programming while interface 1 remained available for UART.

First inspect the **Ubuntu host**, outside Docker:

```bash
lsusb -d 0403:6010
lsusb -t
```

The verified topology was bus 1, port 3, device 018, interfaces 0 and 1.
USB device numbers and topology can change after reconnection. Use current
values when checking ownership or permissions:

```bash
# Example USB device path from the verified session:
sudo fuser -v /dev/bus/usb/001/018
```

From the Compose directory, check permissions inside the running container:

```bash
docker compose exec ide sh -lc 'id; ls -l /dev/bus/usb/001/018'
```

If the service has exited, use a temporary shell instead:

```bash
docker compose run --rm --entrypoint sh ide -lc \
  'id; ls -l /dev/bus/usb/001/018'
```

Close Programmer before releasing its JTAG interface. **Only if the current
USB topology matches bus 1, port 3, interface 0**, run on Ubuntu:

```bash
printf '%s' '1-3:1.0' | sudo tee /sys/bus/usb/drivers/ftdi_sio/unbind
```

`1-3:1.0` is a topology/interface identifier, not device number `018`.
Adjust it for another port or hub. Do not unbind interface 1 for this
verified setup; it supplies the UART used by the Python client.

Reopen Programmer, query cables, select **`USB Debugger A/0/0/null`**, then
scan the FPGA. Programming succeeded after this targeted unbind. Cable
labels can vary with debugger firmware or the local installation.

Unplugging/reconnecting may bind the serial driver again. To undo the
change explicitly after closing Programmer:

```bash
printf '%s' '1-3:1.0' | sudo tee /sys/bus/usb/drivers/ftdi_sio/bind
```

There is no need to unload `ftdi_sio` globally for this setup.

### Load the bitstream

1. Open **Program Device** in Gowin.
2. Select the working cable and scan/detect the FPGA.
3. Choose **SRAM Program**.
4. Select the newly generated `.fs` under
   `/home/gowin/projects/int8_mlp/gowin/impl/pnr/`.
5. Program and wait for success, then close Programmer.
6. Keep the USB-C cable connected for the UART test.

**SRAM configuration is lost on power removal or reconfiguration.** Reload
the MLP bitstream before testing again. External-flash persistence has not
yet been validated in this workflow.

## Test from Ubuntu after programming

Run the serial client on the Ubuntu HOST. Your existing Docker USB mapping
can serve Gowin Programmer; no Compose change is needed for a host serial client.
Close the programming operation and other serial applications before testing.

```bash
python -m serial.tools.list_ports -v
```

Select the board's UART port from the listing, preferably using its stable
`/dev/serial/by-id/...` path. Do not assume ttyUSB0: JTAG and UART enumerate
as separate interfaces and numbering depends on other devices. If needed,
compare the list with the board disconnected and connected.

```bash
# Replace /dev/ttyUSB1 with the actual UART port from the listing.
python board_uart/board_test.py --port /dev/ttyUSB1 --ping-only
python board_uart/board_test.py --port /dev/ttyUSB1 --count 32
```

The verified UART port was `/dev/ttyUSB1`. The successful run reported:

```text
PASS: USB-C UART ping
00: prediction=7, label=7, all 10 scores exact; round trip 82.4 ms
...
08: prediction=6, label=5, all 10 scores exact; round trip 81.8 ms
...
PASS: 32 board inferences match Python exactly.
Round-trip time includes UART and host overhead; it is not core compute latency.
```

The client accepts `--count` from 1 to 32.
The full test checks all ten signed scores and the prediction for each of
32 included samples, against Python using your current model. A digit can
be misclassified versus the MNIST label and still match the model exactly.
Displayed time is UART round-trip time, not FPGA compute latency.

If access is denied and the port is owned by group dialout, add your user
with `sudo usermod -aG dialout "$USER"`, then log out and back in. Do not run
pip or the client with sudo. If no serial port appears, send `lsusb` and
`python -m serial.tools.list_ports -v` output before changing drivers.
Sipeed documents baud-rate problems in some older debugger firmware; if the
correct bitstream/port produces garbage, check firmware following Sipeed's
instructions rather than changing the FPGA oscillator assumption.

## Packet protocol (binary, 115200 8N1)

One request at a time. Wait for the complete response before sending another.
Incoming bytes during computation or response transmission are discarded.
A failed/partial request must be followed by a fresh complete request. There
is no background stream, automatic retry, sequence number or backpressure.

Request: `A5 5A command [payload] checksum`

- command 00: ping; no payload; checksum 00.
- command 01: 784 signed INT8 bytes in row-major order; checksum is the
  low 8 bits of command plus every payload byte interpreted as unsigned.
- Input is already quantized, not raw 0..255 pixels. Use the supplied
  `reference.input_quantize` for a uint8 image; the bundled samples are
  already quantized. Sending arbitrary raw images bypasses preprocessing.

Response: `5A A5 status [payload] checksum`

- status 00: pong; no payload; 4 total bytes.
- status 01: one prediction byte, then ten little-endian signed INT32
  scores; 45 total bytes. Scores share one scale; no softmax is performed.
- E1: request checksum mismatch; no inference launched.
- E2: packet timeout/framing error; no inference launched.
- E3: unknown command.
- Response checksum is low 8 bits of status plus payload bytes.

The additive checksum detects common transfer errors, but is not a CRC
and does not detect all corruptions. Partial images can overwrite input RAM;
only a full request with valid checksum can start inference, so every good
request fully replaces any previous input. Scores are buffered until done,
then serialized. Reset discards any in-flight request or response.

## File guide

| File | Purpose |
|---|---|
| `rtl/mlp_uart_top.sv` | Reset, request parser, input loading, inference control and response buffering |
| `rtl/uart_8n1.sv` | UART receiver and transmitter |
| `constraints/primer25k.cst` | Pin locations and electrical settings |
| `constraints/primer25k.sdc` | 50 MHz clock and asynchronous interface exceptions |
| `prepare_gowin.py` | Generate the Docker-compatible core copy |
| `generated/mlp_core.sv` | Generated synthesis core; not included until preparation runs |
| `sim/tb_uart.sv` | Bit-level UART testbench using the real MLP core |
| `verify_uart.py` | Generate reference vectors, compile and run UART simulation |
| `board_test.py` | Ping and compare physical FPGA results against Python |
| `requirements.txt` | NumPy and PySerial dependencies |
| `VALIDATION.md` | Original release-time simulation record |

Paths in this table are relative to `board_uart/`. The add-on depends on
the parent project's `rtl/`, `model/`, and `python/reference.py`.

## After changing weights or RTL

From the project root:

```bash
python python/verify.py
python board_uart/verify_uart.py
python board_uart/prepare_gowin.py
```

Then rebuild in Gowin, check timing, program the new bitstream, and rerun
`board_test.py`. The FPGA ROM contents and the host `model/model.npz` must
come from the same export. Changing model files on disk alone does not
update weights already programmed into the FPGA.

## Validation and limits

The release-time `VALIDATION.md` records tests that were completed before
hardware bring-up. Its statements that board tests had not yet been run
are historical; the physical-board results at the top of this README
update that status without changing the existing RTL or protocol.

Completed verification includes:

- UART simulation at divisors 8 and 434, each with three full inferences
  using two distinct sample images and one repeat after reset.
- Exact prediction and all ten score comparisons against Python.
- Ping, bad request checksum, incomplete-packet timeout, framing error,
  unknown command, and reset recovery.
- Host packet/checksum handling, signed little-endian score decoding,
  partial reads, and error-response rejection.
- Gowin place-and-route with zero setup/hold violations at 50 MHz.
- Successful SRAM programming and 32 physical-board inferences matching
  Python exactly through the dock's USB-C UART.

These results cover the tested configuration and inputs, not every possible
input or fault. Direct measurement of core cycle latency, sustained maximum
throughput, persistent flash programming, and arbitrary handwriting accuracy
remain separate tasks. No drawing interface is included in this add-on.