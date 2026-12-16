open_checkpoint [lindex $argv 0]
foreach l {i___8 i___12} {
    set c [get_cells i_croc_soc/i_croc/i_main_xbar/$l]
    puts "LUT $l [get_property REF_NAME $c] INIT=[get_property INIT $c]"
    foreach p [get_pins -of_objects $c -filter {DIRECTION == IN}] {
        puts "  [get_property REF_PIN_NAME $p] <- [get_nets -of_objects $p]"
    }
}
