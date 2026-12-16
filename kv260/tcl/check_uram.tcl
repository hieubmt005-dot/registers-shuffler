open_checkpoint [lindex $argv 0]
foreach c [get_cells -hier -filter {REF_NAME == URAM288}] {
    puts "URAM: $c"
    foreach p {EN_A RDB_WR_A} {
        set pin [get_pins -quiet $c/$p]
        if {$pin eq ""} { puts "  $p: pin not found"; continue }
        set net [get_nets -quiet -of_objects $pin]
        set drv [get_cells -quiet -of_objects [get_pins -quiet -leaf -of_objects $net -filter {DIRECTION == OUT}]]
        puts "  $p <- net $net  driver [get_property -quiet REF_NAME $drv] $drv"
    }
}
