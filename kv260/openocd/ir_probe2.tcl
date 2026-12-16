# Shift-path test: capture value (field 1) then the 32 ones we shifted in (field 2).
# A live 32-bit DR returns "<captured> ffffffff"; a dead TDO returns "00000000 00000000".
init
foreach ir {0x249 0x922 0x923 0x902} {
    irscan zynqmp.tap $ir
    echo "IR $ir -> [drscan zynqmp.tap 32 0xffffffff 32 0]"
}
shutdown
