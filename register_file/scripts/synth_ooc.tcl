# -----------------------------------------------------------------------------
# synth_ooc.tcl - Vivado out-of-context synthesis of one RF configuration
# Usage (from register_file/):
#   vivado -mode batch -nojournal -source scripts/synth_ooc.tcl \
#          -tclargs <B> <XM> <ND> <CLK_NS> <OUT_DIR>
# Output in OUT_DIR: utilization.rpt, timing_summary.rpt, timing_paths.rpt,
#                    summary.csv (one line: config, LUT, FF, CARRY, WNS)
# -----------------------------------------------------------------------------
lassign $argv B XM ND CLK_NS OUT        ;# command-line arguments after -tclargs

set part xck26-sfvc784-2LV-c            ;# K26 SOM on the KV260
set rtl  rtl/rtl_b$B
set top  cve2_register_file_shuffle_b$B

# RTL of this baseline only (module names end in _bN, so no clash)
read_verilog -sv [list \
  $rtl/rf_xor_mask_b$B.sv $rtl/rf_shuffle_ctrl_b$B.sv $rtl/rf_perm_gen_b$B.sv \
  $rtl/rf_addr_map_b$B.sv $rtl/rf_phys_array_b$B.sv $rtl/$top.sv]

# Constraints are written to a file first, because XDC cannot use Tcl variables.
# I/O delay = 30% of the period on each side: the core logic around the RF is
# assumed to use 30% before raddr/wdata arrive and 30% after rdata leaves, so
# the combinational read path (raddr -> mux -> XOR -> rdata) gets 40% of the cycle.
set iod [expr {0.3 * $CLK_NS}]
set fp  [open $OUT/ooc.xdc w]
puts $fp "create_clock -name clk -period $CLK_NS \[get_ports clk_i\]"
puts $fp "set_input_delay  -clock clk $iod \[get_ports -filter {DIRECTION == IN && NAME != clk_i}\]"
puts $fp "set_output_delay -clock clk $iod \[get_ports -filter {DIRECTION == OUT}\]"
close $fp
read_xdc -mode out_of_context $OUT/ooc.xdc

# B1 has no NumDummy parameter
set gen [list XorMask=$XM]
if {$B != 1} { lappend gen NumDummy=$ND }

# out_of_context: no IBUF/OBUF/BUFG, ports stay internal nets
synth_design -top $top -part $part -mode out_of_context -generic $gen

report_utilization                  -file $OUT/utilization.rpt
report_timing_summary -max_paths 10 -file $OUT/timing_summary.rpt
report_timing -max_paths 5 -nworst 1 -file $OUT/timing_paths.rpt

# one-line summary for the overhead table
set lut   [llength [get_cells -hier -filter {IS_PRIMITIVE && REF_NAME =~ LUT*}]]
set ff    [llength [get_cells -hier -filter {IS_PRIMITIVE && REF_NAME =~ FD*}]]
set carry [llength [get_cells -hier -filter {IS_PRIMITIVE && REF_NAME =~ CARRY*}]]
set wns   [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set fp [open $OUT/summary.csv w]
puts $fp "b$B,nd$ND,xm$XM,clk_ns=$CLK_NS,lut=$lut,ff=$ff,carry=$carry,wns=$wns"
close $fp
puts "SUMMARY: b$B nd$ND xm$XM  LUT=$lut FF=$ff CARRY=$carry WNS=$wns ns"
