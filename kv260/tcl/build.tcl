# KV260 build for croc_kv260: in-memory (non-project) batch flow.
# Usage (from kv260/): vivado -mode batch -source tcl/build.tcl -tclargs \
#        <flist.tcl> <out_dir> <B> <ND> <XM> <PL_MHZ>
lassign $argv flist out B ND XM pl_mhz
set part xck26-sfvc784-2LV-c
set here [file dirname [file dirname [file normalize [info script]]]]
file mkdir $out

create_project -in_memory -part $part          ;# add_files in the bender script needs a project
set_property target_language Verilog [current_project]

# ---------------- Block design: PS (pl_clk0 only) + clk_wiz 20 MHz ----------------
create_bd_design -dir $out/bd ps
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e ps_0
# No AXI masters (their aclk pins would need a clock); enable PL clock 0.
# The PS settings here are NOT applied by a JTAG load: the real pl_clk0 is
# whatever the boot firmware/Linux set. PL0 FREQMHZ only sets the XDC clock
# and the clk_wiz input frequency -> must match the measured pl_clk0.
set_property -dict [list \
  CONFIG.PSU__USE__M_AXI_GP0 {0} \
  CONFIG.PSU__USE__M_AXI_GP1 {0} \
  CONFIG.PSU__USE__M_AXI_GP2 {0} \
  CONFIG.PSU__FPGA_PL0_ENABLE {1} \
  CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ $pl_mhz \
] [get_bd_cells ps_0]

create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz clkwiz_0
set_property -dict [list \
  CONFIG.PRIM_SOURCE {No_buffer} \
  CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {20.000} \
  CONFIG.USE_RESET {false} \
  CONFIG.USE_LOCKED {true} \
] [get_bd_cells clkwiz_0]
connect_bd_net [get_bd_pins ps_0/pl_clk0] [get_bd_pins clkwiz_0/clk_in1]

create_bd_port -dir O -type clk clk_20
create_bd_port -dir O locked
connect_bd_net [get_bd_pins clkwiz_0/clk_out1] [get_bd_ports clk_20]
connect_bd_net [get_bd_pins clkwiz_0/locked]   [get_bd_ports locked]

validate_bd_design
save_bd_design
set bd_file [get_files ps.bd]
# Non-project: synthesize BD IPs together with the top (no OOC checkpoints)
set_property synth_checkpoint_mode None $bd_file
generate_target all $bd_file
add_files -norecurse [make_wrapper -files $bd_file -top]

# ---------------- Croc RTL (bender list, bscane variant) ----------------
source $flist
add_files -norecurse $here/rtl/croc_kv260.sv
set defs [concat [get_property verilog_define [current_fileset]] \
                 "RF_BASELINE=$B" "RF_ND=$ND" "RF_XOR_MASK=$XM"]
set_property verilog_define $defs [current_fileset]
puts "INFO: verilog_define = $defs"

# ---------------- Synthesis ----------------
synth_design -top croc_kv260 -part $part
# JTAG TCK out of BSCANE2 (USER3): 10 MHz max, async to the SoC clock (dmi_cdc handles the CDC)
set tck [get_pins -quiet -hier -filter {NAME =~ *i_tap_dtmcs/TCK}]
if {[llength $tck]} {
  create_clock -name jtag_tck -period 100.0 $tck
  set_clock_groups -asynchronous -group [get_clocks jtag_tck] \
                   -group [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *clkwiz_0/clk_out1}]]
} else {
  puts "WARNING: BSCANE2 TCK pin not found - check that the flist uses dmi_bscane_tap.sv"
}
write_checkpoint -force $out/post_synth.dcp
report_utilization -file $out/util_synth.rpt

# ---------------- Implementation ----------------
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/post_route.dcp
report_utilization            -file $out/util.rpt
report_utilization -hierarchical -hierarchical_depth 6 -file $out/util_hier.rpt
report_timing_summary         -file $out/timing_summary.rpt
report_clock_interaction      -file $out/clock_interaction.rpt
report_drc                    -file $out/drc.rpt

# Stop before the bitstream if timing fails
set trep [report_timing_summary -no_header -no_detailed_paths -return_string]
if {![string match -nocase {*timing constraints are met*} $trep]} {
  puts "ERROR: timing not met, see $out/timing_summary.rpt"
  exit 1
}
write_bitstream -force $out/croc_kv260.bit
puts "INFO: bitstream $out/croc_kv260.bit"
