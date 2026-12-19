#==============================================================================
# CRC/checksum accelerator - Synopsys VCS flow
#
#   make directed              DATA_W=32           # plain-SV smoke test
#   make compile               DATA_W=32           # build UVM simv
#   make run TEST=<test>       DATA_W=32 SEED=1    # run one UVM test
#   make regress               DATA_W=32           # all tests x SEEDS
#   make regress_all                               # regress for DATA_W 8, 32, 64
#   make cov                   DATA_W=32           # URG coverage report
#   make verdi                 DATA_W=32           # open last FSDB in Verdi
#   make models                                    # Python/C model self-checks
#   make clean
#
# Options: FIFO_DEPTH=8  VERB=UVM_MEDIUM  WAVES=0|vcd|fsdb  COV=1|0  KDB=1|0 (set 0 on VCS < 2018)
#==============================================================================
DATA_W     ?= 32
FIFO_DEPTH ?= 8
TEST       ?= known_vector_test
SEED       ?= 1
SEEDS      ?= 1 2 3
VERB       ?= UVM_MEDIUM
WAVES      ?= 0
COV        ?= 1

TESTS = reg_reset_test reg_rw_test known_vector_test preset_sweep_test checksum_test \
        apb_mode_random_test axis_mode_random_test backpressure_test back_to_back_test \
        error_test soft_reset_test perf_test corner_case_test

BUILD   = sim/dw$(DATA_W)_fd$(FIFO_DEPTH)
LOGS    = $(BUILD)/logs
SIMV    = $(BUILD)/simv
COV_DIR = $(BUILD)/cov.vdb

DEFINES = +define+CRC_DATA_W=$(DATA_W) +define+CRC_FIFO_DEPTH=$(FIFO_DEPTH)
KDB      ?= 1
ifeq ($(KDB),1)
  KDB_OPT = -kdb
endif
VCS_BASE = vcs -full64 -sverilog -timescale=1ns/1ps -debug_access+all $(KDB_OPT) \
           +lint=TFIPC-L -assert svaext $(DEFINES)

CM_TYPES = line+cond+fsm+tgl+branch+assert
ifeq ($(COV),1)
  CM_COMP = -cm $(CM_TYPES) -cm_dir $(COV_DIR)
  CM_RUN  = -cm $(CM_TYPES) -cm_dir $(COV_DIR) -cm_name $(TEST)_s$(SEED)
endif

ifeq ($(WAVES),vcd)
  WAVE_DEF = +define+DUMP_VCD
endif
ifeq ($(WAVES),fsdb)
  WAVE_DEF = +define+DUMP_FSDB
endif

.PHONY: all directed compile run regress regress_all cov verdi models clean

all: compile

$(LOGS):
	mkdir -p $(LOGS)

#------------------------------------------------------------------------------
# Directed (non-UVM) testbench
#------------------------------------------------------------------------------
directed: | $(LOGS)
	$(VCS_BASE) $(WAVE_DEF) -f rtl/rtl.f tb/sva/crc_sva.sv tb/directed/tb_crc_directed.sv \
	  -top tb_crc_directed -Mdir=$(BUILD)/csrc_directed -o $(BUILD)/simv_directed -l $(LOGS)/compile_directed.log
	$(BUILD)/simv_directed -l $(LOGS)/run_directed.log
	@grep -E "TEST PASSED|TEST FAILED" $(LOGS)/run_directed.log

#------------------------------------------------------------------------------
# UVM testbench
#------------------------------------------------------------------------------
compile: | $(LOGS)
	$(VCS_BASE) -ntb_opts uvm-1.2 $(WAVE_DEF) $(CM_COMP) \
	  -f rtl/rtl.f -f tb/uvm/uvm.f -top tb_top -Mdir=$(BUILD)/csrc_uvm -o $(SIMV) -l $(LOGS)/compile.log

run: | $(LOGS)
	$(SIMV) +UVM_TESTNAME=$(TEST) +ntb_random_seed=$(SEED) \
	  +UVM_VERBOSITY=$(VERB) $(CM_RUN) -l $(LOGS)/$(TEST)_s$(SEED).log
	@grep -E "TEST PASSED|TEST FAILED" $(LOGS)/$(TEST)_s$(SEED).log

regress: compile
	@for t in $(TESTS); do for s in $(SEEDS); do \
	  $(MAKE) --no-print-directory run TEST=$$t SEED=$$s DATA_W=$(DATA_W) FIFO_DEPTH=$(FIFO_DEPTH) VERB=UVM_LOW || true; \
	done; done
	@sh scripts/summary.sh $(LOGS)

regress_all:
	@for w in 8 32 64; do $(MAKE) --no-print-directory regress DATA_W=$$w; done

cov:
	urg -dir $(COV_DIR) -report $(BUILD)/urgReport -format both
	@echo "Open $(BUILD)/urgReport/dashboard.html (text: $(BUILD)/urgReport/dashboard.txt)"

verdi:
	verdi -ssf waves.fsdb -dbdir $(SIMV).daidir &

#------------------------------------------------------------------------------
models:
	python3 scripts/check_models.py
	python3 scripts/cycle_model.py

clean:
	rm -rf sim/dw* csrc ucli.key vc_hdrs.h novas* verdiLog *.vcd *.fsdb DVEfiles
