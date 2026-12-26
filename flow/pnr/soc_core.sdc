# Sign-off timing constraints for soc_core.
# CLOCK_PERIOD comes from the flow configuration.
set period $::env(CLOCK_PERIOD)
create_clock -name clk -period $period [get_ports clk]
set_clock_uncertainty 0.25 [get_clocks clk]
set_clock_transition 0.15 [get_clocks clk]
set_propagated_clock [get_clocks clk]

# The RAM sits on the same chip and gets the same clock, so its clock also
# arrives after a tree delay. A virtual clock with an estimated latency stands
# in for it. Without this, outputs lose and inputs miss a whole tree delay.
create_clock -name ram_clk -period $period
set_clock_latency 1.0 [get_clocks ram_clk]
set_clock_uncertainty 0.25 [get_clocks ram_clk]

# RAM timing: 30 % of the cycle from clock to read data, 15 % setup at its inputs
set ram_in  [get_ports {ram_i_rdata[*] ram_d_rdata[*]}]
set ram_out [get_ports {ram_i_addr[*] ram_d_en ram_d_wstrb[*] ram_d_addr[*] ram_d_wdata[*]}]
set_input_delay  -max [expr 0.30 * $period] -clock ram_clk $ram_in
set_input_delay  -min 0.5 -clock ram_clk $ram_in
set_output_delay -max [expr 0.15 * $period] -clock ram_clk $ram_out
set_output_delay -min 0 -clock ram_clk $ram_out

# Slow pins. Inputs pass through two-flop synchronisers, so they are not timed.
set_output_delay -max [expr 0.20 * $period] -clock clk [get_ports {uart_tx gpio_out[*] gpio_oe[*] core_sleep}]
set_output_delay -min 0 -clock clk [get_ports {uart_tx gpio_out[*] gpio_oe[*] core_sleep}]
set_false_path -from [get_ports {uart_rx gpio_in[*] arst_n}]

# Functional mode: scan test hooks are off
set_case_analysis 0 [get_ports test_mode]

set_driving_cell -lib_cell sky130_fd_sc_hd__inv_2 -pin Y [all_inputs]
set_load 0.033 [all_outputs]

# Slew and capacitance are checked against the limits in the timing library.
