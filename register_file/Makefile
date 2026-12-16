# Shuffled register file (Registers Shuffler)
#   B=1 : shuffle only 
#   B=2 : shuffle + dummy 
#   B=3 : B2 + reshuffle 

#   ND    : number of dummy registers 
#   lint  : Verilator lint of the RTL only
#   sim   : build + run testbench with Verilator 
#   wave  : open GTKWave
#   clean : remove file log 

B       ?= 2
ND      ?= 8
RTL_DIR := rtl/rtl_b$(B)

RTL     := $(RTL_DIR)/rf_xor_mask_b$(B).sv $(RTL_DIR)/rf_shuffle_ctrl_b$(B).sv \
           $(RTL_DIR)/rf_perm_gen_b$(B).sv \
           $(RTL_DIR)/rf_addr_map_b$(B).sv \
           $(RTL_DIR)/rf_phys_array_b$(B).sv \
           $(RTL_DIR)/cve2_register_file_shuffle_b$(B).sv
# testbench per baseline
TB_1    := tb/tb_rf_shuffle_b1.sv
TOP_1   := tb_rf_shuffle_b1
TB_2    := tb/tb_rf_shuffle_b2.sv
TOP_2   := tb_rf_shuffle_b2
TB_3    := tb/tb_rf_shuffle_b3.sv
TOP_3   := tb_rf_shuffle_b3
TB      := $(TB_$(B))
TOP     := $(TOP_$(B))
# NumDummy override: only B2/B3 have this parameter (Verilator errors on an unknown -G)
GPAR_2  := -GNumDummy=$(ND)
GPAR_3  := -GNumDummy=$(ND)
GPAR    := $(GPAR_$(B))
# one build folder per baseline and dummy count, so configs never share an executable
ifeq ($(B),1)
BUILD   := build_rf_shuffle_b1
else
BUILD   := build_rf_shuffle_b$(B)_nd$(ND)
endif
# stimulus seed (+seed plusarg), does not change the RF permutation
SEED    ?= 1
# ---------------- unit test model: tb_rf_unit + rf_scoreboard ----------------
#   make unit B=3 SEED=5             build + run one configuration
#   make regress                     B1..B3 x LfsrSeeds x stimulus seeds, logs in logs/
# LfsrSeed in decimal; 2900436072 = 32'hACE1_2468 (default), 3735928559 = 32'hDEAD_BEEF
LS        ?= 2900436072
XM        ?= 0
CYCLES    ?= 5000
SEEDS     ?= 1 2 3 4 5
LSEEDS    ?= 2900436072 1 3735928559

# all three baselines are compiled together (module names differ: _b1/_b2/_b3)
RF_FILES   = rf_xor_mask_b$(1).sv rf_shuffle_ctrl_b$(1).sv rf_perm_gen_b$(1).sv rf_addr_map_b$(1).sv \
             rf_phys_array_b$(1).sv cve2_register_file_shuffle_b$(1).sv
UNIT_RTL  := $(foreach b,1 2 3,$(addprefix rtl/rtl_b$(b)/,$(call RF_FILES,$(b))))
UNIT_TB   := tb/rf_scoreboard.sv tb/tb_rf_unit.sv
UNIT_DIR   = build_unit_b$(B)_nd$(ND)_ls$(LS)_xm$(XM)

$(UNIT_DIR)/Vtb_rf_unit: $(UNIT_RTL) $(UNIT_TB)
	verilator --binary --timing --trace -Wno-fatal --timescale 1ns/1ps \
	  -GB=$(B) -GNumDummy=$(ND) -GLfsrSeed=$(LS) -GXorMask=$(XM) \
	  --top-module tb_rf_unit -Mdir $(UNIT_DIR) $(UNIT_RTL) $(UNIT_TB)

build_unit: $(UNIT_DIR)/Vtb_rf_unit

unit: $(UNIT_DIR)/Vtb_rf_unit
	./$(UNIT_DIR)/Vtb_rf_unit +seed=$(SEED) +cycles=$(CYCLES)

# $$ = a literal $ for the shell; every config runs, the exit code is 1 if any failed
regress:
	@mkdir -p logs; fail=0; \
	for b in 1 2 3; do \
	  for ls in $(LSEEDS); do \
	    $(MAKE) --no-print-directory build_unit B=$$b LS=$$ls XM=$(XM) || exit 1; \
	    for s in $(SEEDS); do \
	      log=logs/unit_b$${b}_nd$(ND)_ls$${ls}_xm$(XM)_s$${s}.log; \
	      ./build_unit_b$${b}_nd$(ND)_ls$${ls}_xm$(XM)/Vtb_rf_unit +seed=$$s +cycles=$(CYCLES) > $$log 2>&1; \
	      if grep -q '\*\*\* PASS' $$log; then echo "PASS  $$log"; \
	      else echo "FAIL  $$log"; fail=1; fi; \
	    done; \
	  done; \
	done; \
	exit $$fail
ifeq ($(filter 0,$(B))$(TB),)
$(error Unsupported B='$(B)'; choose 1, 2 or 3)
endif

.PHONY: lint sim wave xsim clean build_unit unit regress

lint:
	verilator --lint-only -Wall --top-module cve2_register_file_shuffle_b$(B) $(GPAR) $(RTL)

# --binary: generate main() + build exe; --timing: support #delay in the TB
$(BUILD)/V$(TOP): $(RTL) $(TB)
	verilator --binary --timing --trace -Wno-fatal --timescale 1ns/1ps $(GPAR) \
	  --top-module $(TOP) -Mdir $(BUILD) $(RTL) $(TB)

sim: $(BUILD)/V$(TOP)
	./$(BUILD)/V$(TOP) +seed=$(SEED)

wave: $(BUILD)/V$(TOP)
	./$(BUILD)/V$(TOP) +seed=$(SEED) +dump
	gtkwave $(TOP).vcd &

clean:
	rm -rf build_rf_shuffle* xsim.dir .Xil tb_rf_shuffle*.vcd tb_rf_shuffle*_snap.wdb \
	       xvlog.log xvlog.pb xelab.log xelab.pb xsim.log xsim.jou webtalk* build_unit_* logs tb_rf_unit.vcd

# ---------------- Vivado OOC synthesis (the RF block alone, no I/O buffers) ----------------
#   make synth B=2 XM=1          one configuration, reports in synth/b2_nd8_xm1/
#   make synth_all               B1..B3 x XM 0/1, then prints all summary lines
#   CLK_NS = clock period in ns used for the timing report (10 = 100 MHz)
CLK_NS    ?= 10
SYN_DIR    = synth/b$(B)_nd$(ND)_xm$(XM)

synth:
	mkdir -p $(SYN_DIR)
	vivado -mode batch -nojournal -log $(SYN_DIR)/vivado.log \
	  -source scripts/synth_ooc.tcl -tclargs $(B) $(XM) $(ND) $(CLK_NS) $(SYN_DIR)

synth_all:
	for b in 1 2 3; do for xm in 0 1; do \
	  $(MAKE) --no-print-directory synth B=$$b XM=$$xm || exit 1; \
	done; done
	cat synth/*/summary.csv

.PHONY: synth synth_all

# ---------------- TVLA on simulation (leakage proxies from the stored words) ----------------
#   make tvla B=2 XM=1             one config, t-values in tvla/t_<tag>.txt + summary
#   make tvla B=0                  B0 = original cve2_register_file_ff (no shuffle, no mask)
#   make tvla B=2 XM=1 TSEED=0     same seed_i in every trace (fixed-seed attack)
#   make tvla_all                  B0 + B1..B3 x XM 0/1, then one summary for all
#   TRACES = traces per config (fixed + random groups together)
# Recipes use the "target: deps ; command" form, so no TAB is needed (safe to paste).
CVE2_RF   ?= ../../../../rtl/cve2/cve2_register_file_ff.sv
TRACES    ?= 20000
TSEED     ?= 1
TVLA_ARG   = $(if $(filter 1,$(TSEED)),,+fixseed)
TVLA_TAG   = b$(B)_nd$(ND)_xm$(XM)$(if $(filter 1,$(TSEED)),,_fixedseed)
TVLA_DIR   = build_tvla_b$(B)_nd$(ND)_xm$(XM)
TVLA_SRC   = $(CVE2_RF) $(UNIT_RTL) tb/tb_rf_tvla.sv

$(TVLA_DIR)/Vtb_rf_tvla: $(TVLA_SRC) ; \
  verilator --binary --timing -Wno-fatal --timescale 1ns/1ps \
    -GB=$(B) -GNumDummy=$(ND) -GXorMask=$(XM) \
    --top-module tb_rf_tvla -Mdir $(TVLA_DIR) $(TVLA_SRC)

tvla: $(TVLA_DIR)/Vtb_rf_tvla ; \
  mkdir -p tvla && \
  ./$(TVLA_DIR)/Vtb_rf_tvla +traces=$(TRACES) $(TVLA_ARG) +out=tvla/t_$(TVLA_TAG).txt && \
  python3 scripts/tvla_report.py tvla/t_$(TVLA_TAG).txt

tvla_all: ; \
  $(MAKE) --no-print-directory tvla B=0 XM=0 || exit 1; \
  for b in 1 2 3; do for xm in 0 1; do \
    $(MAKE) --no-print-directory tvla B=$$b XM=$$xm || exit 1; \
  done; done; \
  python3 scripts/tvla_report.py tvla/t_*.txt > tvla/summary.txt && cat tvla/summary.txt

.PHONY: tvla tvla_all
