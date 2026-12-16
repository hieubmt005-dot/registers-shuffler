# Program the K26 PL over JTAG (local hw_server). Usage:
#   vivado -mode batch -source tcl/program.tcl -tclargs <bitfile>
set bit [lindex $argv 0]
open_hw_manager
connect_hw_server                      ;# starts/attaches to a local hw_server
open_hw_target                         ;# first (only) cable
# The ZynqMP chain shows the PL device (xck26_*) and arm_dap_*; pick the PL one
set dev [lindex [get_hw_devices xck26*] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "INFO: programmed $dev with $bit"
close_hw_target
disconnect_hw_server
close_hw_manager
