# Load and run one Croc program on the KV260 through the debugger, then print a detailed report.
# Usage (OpenOCD running, safe_boot done, telnet localhost 4444):
#   source openocd/run_prog.tcl
#   run_prog <prog.elf> [wait_ms] [check_addr] [expected]
#   e.g. run_prog .../rf_stress.elf 1000 0x10000df0 0x305fba1e
# Notes:
# - Croc's ndmreset is not wired, so the program is started by setting pc/sp/ra directly.
# - ra = 0x02000100 (bootrom _eoc): when main() returns, _eoc writes (ret<<1)|1 to CORESTATUS.

# value of a CSR/GPR as an integer ("reg x" prints "x (/32): 0x....")
proc _rv {r} { return [expr {[lindex [split [reg $r] " "] end]}] }

proc run_prog {elf {wait_ms 1000} {check_addr ""} {expected ""}} {
    riscv set_mem_access sysbus
    halt
    echo "================ run_prog ================"
    echo "ELF        : $elf"
    load_image $elf
    reg mstatus 0x1800          ;# M-mode, interrupts off
    reg mie 0
    reg mtvec 0x02000200        ;# bootrom trap wrapper
    reg sp 0x10001000           ;# top of 4 KiB SRAM (crt0 sets its own sp anyway)
    reg ra 0x02000100           ;# bootrom _eoc
    reg pc 0x10000000           ;# SRAM start (crt0 .vectors)
    reg minstret 0              ;# count retired instructions of this run only
    mww 0x03000008 0            ;# clear CORESTATUS
    echo "Start pc   : 0x10000000, ra = 0x02000100 (_eoc)"
    resume
    sleep $wait_ms
    halt
    set st   [read_memory 0x03000008 32 1]
    set pc   [_rv pc]
    set inst [_rv minstret]
    echo [format "Wait       : %d ms" $wait_ms]
    echo [format "CORESTATUS : 0x%08x  (EOC=%d, return code=%d)" $st [expr {$st & 1}] [expr {$st >> 1}]]
    echo [format "pc now     : 0x%08x  %s" $pc [expr {($pc >= 0x02000100 && $pc < 0x02000200) ? "(in _eoc, program finished)" : ""}]]
    echo [format "minstret   : %d instructions retired" $inst]
    set ok [expr {($st & 1) && (($st >> 1) == 0)}]
    if {$check_addr ne ""} {
        set v [read_memory $check_addr 32 1]
        if {$expected ne ""} {
            set m [expr {$v == $expected}]
            echo [format "Check      : \[0x%08x\] = 0x%08x, expected 0x%08x -> %s" $check_addr $v $expected [expr {$m ? "MATCH" : "MISMATCH"}]]
            set ok [expr {$ok && $m}]
        } else {
            echo [format "Check      : \[0x%08x\] = 0x%08x" $check_addr $v]
        }
    }
    if {($st & 1) == 0} {
        echo [format "RESULT     : TIMEOUT (mcause=0x%x mepc=0x%08x)" [_rv mcause] [_rv mepc]]
    } elseif {$ok} {
        echo "RESULT     : PASS"
    } else {
        echo "RESULT     : FAIL"
    }
    echo "=========================================="
    resume
}

# Measure the SoC clock with mcycle over ~10 s (expected ~20 MHz)
proc measure_clk {{ms 10000}} {
    halt
    set c0 [_rv mcycle]
    resume
    sleep $ms
    halt
    set c1 [_rv mcycle]
    resume
    echo [format "f_soc ~ %.3f MHz" [expr {double($c1 - $c0) / ($ms * 1000.0)}]]
}
