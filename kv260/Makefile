# KV260 bring-up for Croc + shuffled RF. Run from this directory.
#   make flist                 # Croc file list from bender (bscane DMI variant)
#   make bit [B=3 ND=8 XM=1 PL_MHZ=100]   # synth + impl + bitstream (~10-20 min)
#   make prog                  # program PL over JTAG (board connected + booted)
#   make openocd               # start OpenOCD (close Hardware Manager first)
#   make clean
# kv260/ is doc/registers-shuffler/baseline1_1/kv260 -> repo root is 4 levels up
REPO   := $(abspath ../../../..)
B      ?= 3
ND     ?= 8
XM     ?= 1
# PL_MHZ MUST match the pl_clk0 frequency measured on the board
PL_MHZ ?= 100
NAME   := b$(B)_nd$(ND)_xm$(XM)_pl$(PL_MHZ)
OUT    := build/$(NAME)
FLIST  := build/flist.tcl
BIT    := $(OUT)/croc_kv260.bit

.PHONY: flist bit prog openocd clean
flist: $(FLIST)
$(FLIST):
	mkdir -p build
	# -t bscane selects rtl/riscv-dbg/dmi_bscane_tap.sv instead of dmi_jtag_tap.sv
	cd $(REPO) && bender script vivado -t fpga -t xilinx -t synthesis -t bscane \
	    -D COMMON_CELLS_ASSERTS_OFF=1 > $(CURDIR)/$(FLIST)
	@grep -q dmi_bscane_tap $(FLIST) || { echo "ERROR: dmi_bscane_tap missing in flist"; exit 1; }
	@grep -q rf_xor_mask_b3 $(FLIST) || { echo "ERROR: RF files missing in flist"; exit 1; }
	@echo "flist OK: $(FLIST)"

bit: $(BIT)
$(BIT): $(FLIST) rtl/croc_kv260.sv tcl/build.tcl
	mkdir -p $(OUT)
	vivado -mode batch -nojournal -log $(OUT)/vivado.log -source tcl/build.tcl \
	    -tclargs $(FLIST) $(OUT) $(B) $(ND) $(XM) $(PL_MHZ)

prog:
	vivado -mode batch -nojournal -log build/program.log -source tcl/program.tcl -tclargs $(BIT)

openocd:
	openocd -f openocd/croc_kv260.cfg

clean:
	rm -rf build .Xil
