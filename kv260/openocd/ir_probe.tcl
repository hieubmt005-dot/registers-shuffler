# Probe which 12-bit IR value selects IDCODE / Croc DTMCS on the ZynqMP TAP.
# Use: sudo $OCD -f openocd/croc_kv260.cfg -f openocd/ir_probe.tcl
# Only IDCODE / BYPASS / USER3 / USER4 codes are used (no config/program instructions).
# Expected: IDCODE -> 04724093, Croc DTMCS -> 00001071 (version 1, abits 7, idle 1).
init
foreach ir {0x249 0xfc9 0x27f 0x922 0x923 0xfe2 0xfe3 0x8bf} {
    irscan zynqmp.tap $ir
    echo "IR $ir -> [drscan zynqmp.tap 32 0]"
}
shutdown
