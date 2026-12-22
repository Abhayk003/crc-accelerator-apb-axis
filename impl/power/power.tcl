# power.tcl - power of the signed-off layout (run final_v2) with simulated switching activity
#
# Run inside the LibreLane nix-shell:
#   cd ~/crc_accel/impl/power && openroad -no_init -no_splash -exit power.tcl | tee power_report.txt
#
# Inputs: the final layout database and its typical-corner parasitics (SPEF), the sky130 typical
# library, and SAIF files from VCS gate-level simulation (saif_idle/apb/stream.saif in this folder).
# Clock: 36 ns (27.8 MHz), the sign-off clock; the SAIF files were recorded at the same clock.

set pdk  [lindex [glob $::env(HOME)/.ciel/ciel/sky130/versions/*/sky130A] 0]
set run  $::env(HOME)/crc_accel/impl/runs/final_v2/final
set here [file dirname [file normalize [info script]]]

read_liberty $pdk/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
read_db      $run/odb/crc_accelerator_top.odb
create_clock -name clk -period 36 [get_ports clk]
set_propagated_clock [all_clocks]
read_spef    [lindex [glob $run/spef/nom*/*.spef] 0]

puts "\n==================== vectorless estimate (default activity) ===================="
report_power

foreach w {idle apb stream} {
  set f $here/saif_$w.saif
  if {![file exists $f]} { puts "\n(skipping $w: $f not found)"; continue }
  puts "\n==================== workload: $w ($f) ===================="
  read_saif -scope tb_crc_directed/dut $f
  report_activity_annotation
  report_power
}
