create_clock -name clk_50m -period 20.000 -waveform {0.000 10.000} [get_ports {clk}]
# Only raw asynchronous input paths are excluded. Synchronizer stages and
# all internal paths remain timed against the 50 MHz clock.
set_false_path -from [get_ports {uart_rx reset_btn}]
# UART receiver at the PC has no synchronous relationship to clk_50m.
set_false_path -to [get_ports {uart_tx}]
