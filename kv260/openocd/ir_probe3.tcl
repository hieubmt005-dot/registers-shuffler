# DR path-length probe: shift 32 ones; trailing zeros of the result = DR length
# (when the register captures 0). Codes: PS half (high 6) / PL half (low 6).
init
foreach ir {0xfff 0x93f 0x909 0x902 0x922 0x923} {
    irscan zynqmp.tap $ir
    echo "IR $ir -> [drscan zynqmp.tap 32 0xffffffff]"
}
shutdown
