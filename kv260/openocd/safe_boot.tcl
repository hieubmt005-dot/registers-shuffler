# Preload "j ." into SRAM via raw DMI/SBA, then examine (avoids WFI poison).
proc dmi_w {addr data} {
    irscan zynqmp.tap 0x923
    drscan zynqmp.tap 2 2 32 $data 7 $addr
    runtest 20
}
proc safe_boot {} {
    dmi_w 0x10 0x00000001
    dmi_w 0x38 0x00040000
    dmi_w 0x39 0x10000000
    dmi_w 0x3c 0x0000006f
    croc.cpu arp_examine
    echo "safe_boot done: run 'halt' then 'reg pc' (expect 0x10000000)"
}
