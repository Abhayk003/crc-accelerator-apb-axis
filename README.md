# CRC / Checksum Accelerator with APB Control and AXI4-Stream Data Path

Processor-independent, parameterized SystemVerilog IP that computes CRC-8/16/32 (any polynomial, set at runtime) and the 16-bit Internet checksum. It has an APB3 control/status interface, an AXI4-Stream data interface with a synchronous FIFO, and a UVM verification environment for Synopsys VCS.

```
crc_accel/
├── rtl/                      synthesizable design
│   ├── crc_accel_pkg.sv      register map, encodings, CRC functions
│   ├── crc_accelerator_top.sv
│   ├── apb_regs.sv           APB3 slave + 12 registers
│   ├── axis_rx.sv            AXI4-Stream slave
│   ├── sync_fifo.sv          parameterized FWFT FIFO
│   ├── input_mux.sv          APB DATA_IN / stream source select (+ APB word packing)
│   ├── ctrl_fsm.sv           IDLE→LOAD→RUN→FINAL, cycle/byte counters
│   ├── crc_engine.sv         universal parallel CRC (DATA_W bits/cycle)
│   ├── csum_unit.sv          RFC 1071 checksum
│   └── rtl.f                 file list
├── tb/
│   ├── sva/crc_sva.sv        protocol + design assertions (bind)
│   ├── directed/tb_crc_directed.sv   self-checking plain-SV testbench
│   └── uvm/                  UVM environment
│       ├── tb_top.sv, apb_if.sv, axis_if.sv, crc_uvm_pkg.sv
│       ├── apb_agent.svh, axis_agent.svh, crc_reg_model.svh (RAL)
│       ├── crc_scoreboard.svh, crc_coverage.svh, crc_env.svh
│       ├── crc_vseqs.svh, crc_tests.svh   (12 tests)
│       ├── dpi/crc_ref.c     golden C reference model (DPI-C)
│       └── uvm.f
├── scripts/
│   ├── check_models.py       C model vs zlib + RTL-arithmetic mirror
│   ├── cycle_model.py        cycle-accurate Python translation of the RTL
│   └── summary.sh            regression pass/fail table
└── Makefile
```

---

## 1. Running on Synopsys VCS: step by step

### Step 0: Set up the tools
Copy the `crc_accel` folder to the Linux machine where VCS is installed, then load the tools. Use your lab's method:

```bash
module load vcs verdi            # if your site uses environment modules
# or
source /path/to/synopsys_setup.sh   # sets VCS_HOME, VERDI_HOME, PATH, license
```

Check the setup:

```bash
which vcs && vcs -ID            # prints the VCS version
echo $VCS_HOME
echo $SNPSLMD_LICENSE_FILE      # (or LM_LICENSE_FILE) license server must be set
gcc --version                   # needed for the DPI-C model
```

VCS 2018 or newer is recommended. UVM 1.2 is bundled with VCS and selected with `-ntb_opts uvm-1.2`.

### Step 1 (optional): Model self-checks
```bash
cd crc_accel
make models
```
This compiles the C reference model and compares it with Python `zlib`/`binascii` and the catalogue check values. It then runs the cycle-accurate Python model of the RTL for DATA_W = 8, 32 and 64. Expect `RESULT: PASS` twice.

### Step 2: Directed smoke test (no UVM)
```bash
make directed DATA_W=32
```
This compiles the RTL, the SVA bind file and `tb_crc_directed.sv`, then runs the test. The log ends with a performance table and `**** TEST PASSED ****`.

Logs are written to `sim/dw32_fd8/logs/`.

### Step 3: Compile the UVM testbench
```bash
make compile DATA_W=32
```
The equivalent manual command, run from `crc_accel/`, is:
```bash
vcs -full64 -sverilog -timescale=1ns/1ps -ntb_opts uvm-1.2 -debug_access+all -kdb \
    -assert svaext +define+CRC_DATA_W=32 +define+CRC_FIFO_DEPTH=8 \
    -cm line+cond+fsm+tgl+branch+assert -cm_dir sim/dw32_fd8/cov.vdb \
    -f rtl/rtl.f -f tb/uvm/uvm.f -top tb_top -o sim/dw32_fd8/simv -l compile.log
```
Check `compile.log` for `Error-`. Lint warnings are not fatal.

### Step 4: Run one test
```bash
make run TEST=known_vector_test SEED=1
# manual:
sim/dw32_fd8/simv +UVM_TESTNAME=known_vector_test +ntb_random_seed=1 +UVM_VERBOSITY=UVM_MEDIUM \
    -cm line+cond+fsm+tgl+branch+assert -cm_dir sim/dw32_fd8/cov.vdb -cm_name kv_s1
```
At the end of the log:
- `SB_REPORT packets checked: N   mismatches: 0`
- `COV ...` coverage percentages
- `**** TEST PASSED ****`

| Test | What it checks |
|---|---|
| `reg_reset_test` | reset value of every register (`uvm_reg_hw_reset_seq`) |
| `reg_rw_test` | RW registers read back, RO registers ignore writes |
| `known_vector_test` | "123456789" check values for all presets + custom configs, both modes |
| `preset_sweep_test` | every preset, every custom width × refin × refout |
| `checksum_test` | RFC 1071 example, odd/even lengths, all-zero / all-ones |
| `apb_mode_random_test` | 40 random packets via DATA_IN |
| `axis_mode_random_test` | every TKEEP tail + 60 random packets with idle gaps |
| `backpressure_test` | FIFO fills before START (TREADY low), random idle cycles |
| `back_to_back_test` | 20 stream packets with no gaps, then APB packets |
| `error_test` | PSLVERR cases, config lock while busy, STATUS.ERR W1C |
| `soft_reset_test` | abort an APB packet, flush a queued stream packet |
| `perf_test` | cycles per packet for 64/512/1500 B in both modes (prints a table) |

Add `VERB=UVM_HIGH` to see every bus transfer.

### Step 5: Full regression
```bash
make regress DATA_W=32 SEEDS="1 2 3"    # 12 tests × 3 seeds, then a PASS/FAIL table
make regress_all                        # the same for DATA_W = 8, 32, 64
```
Each DATA_W gets its own build directory, for example `sim/dw64_fd8/`.

### Step 6: Coverage
```bash
make cov DATA_W=32
firefox sim/dw32_fd8/urgReport/dashboard.html     # or read dashboard.txt
# interactive:
verdi -cov -covdir sim/dw32_fd8/cov.vdb &
```
The report merges every test run of that build. It includes code coverage (line/cond/FSM/toggle/branch), assertions and the covergroups `cg_pkt` and `cg_reg`.

### Step 7: Waveforms
Wave dumping is selected at compile time:
```bash
make compile WAVES=fsdb DATA_W=32
make run TEST=back_to_back_test WAVES=fsdb
make verdi                     # opens waves.fsdb with the compiled design database
```
If Verdi is not available, use `WAVES=vcd` and open `waves.vcd` in DVE or GTKWave.

### Step 8: Collect results for the report
- **Bit-exact correctness:** the `SB_REPORT` mismatch count (must be 0) across the regression, plus coverage from Step 6.
- **Throughput and cycles per packet:** run `make run TEST=perf_test DATA_W=8|32|64` and copy the `PERF` table.

### Troubleshooting
| Symptom | Fix |
|---|---|
| `Error-[UCLI_OPTION] -kdb` / unknown option | old VCS: `make ... KDB=0` |
| License checkout failed | check `SNPSLMD_LICENSE_FILE` / `LM_LICENSE_FILE` |
| `uvm_pkg` not found | make sure `-ntb_opts uvm-1.2` is present (Makefile does this) |
| `Undefined symbol crc_ref_init` | `tb/uvm/dpi/crc_ref.c` must be in the compile (it is in `uvm.f`) |
| `$fsdbDumpvars` unknown | compile with `KDB=1` and Verdi set up, or use `WAVES=vcd` |
| 32-bit machine | remove `-full64` from `VCS_BASE` |

---

## 2. Programming model

| Offset | Register | Access | Reset | Fields |
|---|---|---|---|---|
| 0x00 | CTRL | RW | 0 | [0] ENABLE, [1] START (W1, self-clear), [2] SOFT_RST (W1, self-clear), [3] SRC_SEL (0 = APB, 1 = stream; locked while busy), [4] IRQ_EN |
| 0x04 | CFG | RW | 0 | [0] ALGO (1 = checksum), [2:1] CRC_W (00 = 8, 01 = 16, 10 = 32), [3] REFIN, [4] REFOUT, [8:5] PRESET |
| 0x08 | POLY | RW | 0x04C11DB7 | polynomial, normal form |
| 0x0C | INIT | RW | 0xFFFFFFFF | initial value |
| 0x10 | XOROUT | RW | 0xFFFFFFFF | final XOR |
| 0x14 | PKT_LEN | RW | 0 | bytes per packet (APB mode) |
| 0x18 | DATA_IN | WO | – | 4 data bytes, byte 0 = bits [7:0] |
| 0x1C | CRC_RESULT | RO | 0 | result of the last packet |
| 0x20 | STATUS | RO/W1C | 0x4 | [0] BUSY, [1] DONE (W1C), [2] FIFO_EMPTY, [3] FIFO_FULL, [4] ERR (W1C) |
| 0x24 | CYCLE_COUNT | RO | 0 | cycles from first accepted beat to result |
| 0x28 | BYTE_COUNT | RO | 0 | bytes in the last packet |
| 0x2C | IP_INFO | RO | – | [7:0] version, [15:8] DATA_W, [23:16] FIFO_DEPTH |

Presets: 1 CRC-8/SMBUS, 2 CRC-16/CCITT-FALSE, 3 CRC-16/MODBUS, 4 CRC-32, 5 CRC-32C.

**APB mode:** write CFG/POLY/INIT/XOROUT and PKT_LEN, write `CTRL = 0x13`, write ⌈PKT_LEN/4⌉ words to DATA_IN, wait for DONE or irq, read CRC_RESULT, then write `STATUS = 0x2`.

**Stream mode:** configure, write `CTRL = 0x1B`, send the packet on AXI4-Stream ending with TLAST, wait for DONE, read CRC_RESULT. Data may arrive before START; it waits in the FIFO.

---

## 3. Implementation notes (design decisions)

1. **Partial last beat in one cycle.** The engine processes only the bytes whose TKEEP bit is set, in the same cycle. There is no separate byte-by-byte tail state, so the FSM is IDLE → LOAD → RUN → FINAL. For a stream packet: cycles = ⌈N / (DATA_W/8)⌉ + 1.
2. **APB wait states.** All transfers have zero wait states, except a DATA_IN write while the previous word is still being serialized. That only happens when DATA_W = 8; PREADY is then held low.
3. **Byte order.** Little-endian: byte 0 is DATA_IN[7:0] or TDATA[7:0], and it is processed first.
4. **Errors (PSLVERR):** unmapped or misaligned address, a config write while busy, or DATA_IN when no APB packet expects data. An erroring transfer has no effect and sets STATUS.ERR.
5. **DONE** is cleared by W1C, by START, or by SOFT_RST. `irq = IRQ_EN & DONE`.
6. **Clock frequency.** Throughput is reported in bits/cycle; Gbps figures assume 100 MHz. The sky130 layout signs off at 27.8 MHz at the slow corner, about 57 MHz typical (see section 6).

## 4. Verification status of this delivery
- C reference model: matches zlib, binascii and the CRC catalogue check values.
- `check_models.py`: a bit-exact mirror of the RTL arithmetic matches the C model on 9,000 random packets (DATA_W 8/32/64, both modes).
- `cycle_model.py`: a register-by-register Python translation of the RTL passes 657 checks per DATA_W, including errors, soft reset, back-to-back and backpressure. Measured cycles for 1500 B:

| DATA_W | APB mode | Stream mode |
|---|---|---|
| 8  | 1501 | 1501 |
| 32 | 750  | 376  |
| 64 | 750  | 189  |


## 5. Results (Synopsys VCS R-2020.12, UVM 1.2)

| Build | UVM runs | Result |
|---|---|---|
| DATA_W = 8  | 26 (13 tests x 2 seeds) | all passed, 0 mismatches |
| DATA_W = 32 | 39 (13 tests x 3 seeds) | all passed, 0 mismatches |
| DATA_W = 64 | 26 (13 tests x 2 seeds) | all passed, 0 mismatches |

Directed testbench (DATA_W = 32): 405 checks, 0 errors. The 13th test, `corner_case_test`, was added after coverage analysis.

Throughput, 1500-byte CRC-32 packets (measured CYCLE_COUNT):

| DATA_W | APB cycles | Stream cycles | Stream bits/cycle |
|---|---|---|---|
| 8  | 1501 | 1501 | 7.99 |
| 32 | 750  | 376  | 31.91 |
| 64 | 750  | 189  | 63.49 |

Merged coverage (URG):

| DATA_W | Score | Line | Cond | Toggle | FSM | Branch | Assert | Functional |
|---|---|---|---|---|---|---|---|---|
| 8  | 94.70 | 99.02 | 93.44 | 91.41 | 85.71 | 98.84 | 94.44 | 100 |
| 32 | 93.41 | 98.57 | 90.76 | 92.19 | 85.71 | 97.78 | 88.89 | 100 |
| 64 | 93.45 | 98.57 | 90.76 | 92.41 | 85.71 | 97.78 | 88.89 | 100 |

Each remaining code-coverage gap is unreachable (for example the FSM LOAD->IDLE transition and the case `default` arm), occurs only at DATA_W = 8, or is a redundant FIFO guard. None is a missing test.

Logs: `sim/dw<W>_fd8/logs/`. Coverage reports: `sim/dw<W>_fd8/urgReport/dashboard.html`.

## 6. Physical design (sky130, LibreLane)

The DATA_W = 32 configuration was implemented to GDS with the open-source LibreLane 3.0.19 flow (Yosys + slang, OpenROAD, Magic, KLayout, Netgen) on the sky130A PDK (sky130_fd_sc_hd cells), run locally under WSL2.

| Metric | Value |
|---|---|
| Sign-off clock | 36 ns (27.8 MHz), met at all 9 corners |
| Worst setup slack | +3.03 ns at max_ss (slow-corner path 33.0 ns) |
| Typical-corner reg-to-reg path | 17.4 ns (about 57 MHz) |
| Worst hold slack | +0.099 ns, 0 violations |
| DRC / LVS / antenna | Passed / Passed / Passed |
| Die area, utilization | 183,378 um^2, 49.4 % |
| Cells, wire length | 35,075, 238,497 um |
| Design-rule warnings | 11 max slew (slow corner only), 0 max cap, 23 max fanout |

**Closure method.** Placement, routing and timing repair run against a 25 ns clock (`CLOCK_PERIOD` 25, post-global-routing repair enabled, all repair margins 50 %, `SYNTH_ABC_BUFFERING` on). Only the final sign-off timing check uses `impl/signoff_36ns.sdc`, which is LibreLane's default SDC with a 36 ns period. Relaxing the implementation clock instead produced slower layouts.

**Slew cleanup.** With default repair margins the layout closed at 45 ns but had 1,973 slow-corner slew warnings, mostly on control nets such as `soft_rst_pulse` buffered with weak `buf_1` cells. Larger repair margins plus synthesis buffering cut them to 11 and shortened the slow-corner path from 39.4 to 33.0 ns, which allowed the 36 ns sign-off. Reports of that earlier 45 ns layout are in `impl/results/final_v1/`.

**Iteration 2** (registered configuration and aligned polynomial, branch `iteration2-registered-cfg`) was about 30 % faster before layout, but 11-14 % slower and 12 % larger after routing, so the final layout uses the original RTL. The timing of all twelve runs is in `impl/results/all_runs_timing.txt`.

**Known limitations.** 11 max-slew warnings at the slow corner on two nets (worst 1.01 ns against LibreLane's 0.75 ns rule, inside the cells' characterized range) and 23 soft fanout warnings. Power is measured from gate-level simulation activity (section 7).

**Reproduce** (inside the LibreLane nix-shell):

```bash
cd impl
librelane --run-tag final config_final.json
```

Outputs are in `impl/results/final/`: GDS, gate-level netlist, metrics, 9-corner STA summary, slow-corner checks and the DRC/LVS/antenna report.

## 7. Gate-level simulation and power

The post-route netlist (`impl/results/final/crc_accelerator_top.nl.v`) passes the full directed testbench in VCS at the 36 ns sign-off clock: **405 checks, 0 errors**, with the same cycle counts as the RTL (750 cycles APB, 376 cycles stream for 1,500 bytes).

Power is computed by OpenSTA on the final layout at the typical corner (25 C, 1.80 V, nominal SPEF, 27.8 MHz), using switching activity recorded in that gate-level simulation (SAIF). Measured activity covers 7,610 of 7,627 nets.

| Workload (10 x 1,500-byte CRC-32 packets) | Power | Throughput | Energy |
|---|---|---|---|
| Idle (enabled, clock running, no data) | 1.31 mW | - | - |
| APB data mode | 2.86 mW | 0.44 Gbps | 52.5 pJ/byte |
| AXI4-Stream mode | 3.02 mW | 0.86 Gbps | 28.2 pJ/byte (3.5 pJ/bit) |

Leakage is about 0.1 uW; idle power is the clock tree and flip-flop clock pins, so clock gating is the next saving. The flow's vectorless estimate (4.96 mW) is 64 % too high.

**Reproduce.** Gate-level simulation (VCS), from `sim/gls`; the local copies of the cell models only change `default_nettype none` to `wire`, which VCS needs for the sky130 primitives:

```bash
for f in primitives.v sky130_fd_sc_hd.v; do sed 's/`default_nettype none/`default_nettype wire/' ../../tb/gls/sky130/$f > $f; done
vcs -full64 -sverilog -timescale=1ns/1ps '+define+GLS+FUNCTIONAL+UNIT_DELAY=#1+CLK_HALF_NS=18' primitives.v sky130_fd_sc_hd.v ../../impl/results/final/crc_accelerator_top.nl.v ../../tb/directed/tb_crc_directed.sv -top tb_crc_directed -o simv_gls
# add +POWER_RUN=1 (stream), 2 (APB) or 0 (idle) to the define list to write saif_*.saif
```

Power (LibreLane nix-shell, from `impl/power`; the SAIF durations were converted to integers for OpenSTA):

```bash
for w in vectorless idle apb stream; do W=$w openroad -no_init -no_splash -exit power.tcl; done 2>&1 | tee power_report.txt
```

## 8. Layout

| Full chip, metal 1-5 routing | Upper metals and power grid | Standard-cell close-up |
|---|---|---|
| ![](impl/results/final/images/layout_routing.png) | ![](impl/results/final/images/layout_upper_metals.png) | ![](impl/results/final/images/layout_cells.png) |

Rendered from the final GDS with `impl/render_layout.py` (KLayout, sky130 layer colours).
