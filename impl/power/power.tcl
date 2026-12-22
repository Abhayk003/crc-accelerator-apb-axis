# power.tcl - power of the signed-off layout (run final_v2) with simulated switching activity
#
# Run inside the LibreLane nix-shell, from ~/crc_accel/impl/power:
#   for w in vectorless idle apb stream; do W=$w openroad -no_init -no_splash -exit power.tcl; done 2>&1 | tee power_report.txt
#
# Inputs: the final layout database and its typical-corner parasitics (SPEF), the sky130 typical
# library, and SAIF files from VCS gate-level simulation of the post-route netlist at the 36 ns
# sign-off clock (saif_idle/apb/stream.saif in this folder).
#
# VCS writes net-level activity (one entry per net), while OpenSTA's read_saif only matches cell
# pins. So the port activity is read with read_saif, and each internal net's activity is applied
# to all pins on that net with set_power_activity:
#   activity = TC / clock cycles in the window, duty = T1 / (T0 + T1)

set period_ns 36.0
set w    [expr {[info exists ::env(W)] ? $::env(W) : "stream"}]
set pdk  [lindex [glob $::env(HOME)/.ciel/ciel/sky130/versions/*/sky130A] 0]
set run  $::env(HOME)/crc_accel/impl/runs/final_v2/final
set here [file dirname [file normalize [info script]]]

read_liberty $pdk/libs.ref/sky130_fd_sc_hd/lib/sky130_fd_sc_hd__tt_025C_1v80.lib
read_db      $run/odb/crc_accelerator_top.odb
create_clock -name clk -period $period_ns [get_ports clk]
set_propagated_clock [all_clocks]
read_spef    [lindex [glob $run/spef/nom*/*.spef] 0]

proc find_net_by_name {name} {
  set base [string trimleft $name "\\"]
  set unesc [string map {"\\" ""} $name]
  foreach c [list $name $base $unesc [string map {\[ \\\[ \] \\\]} $unesc]] {
    set r [get_nets -quiet $c]
    if {[llength $r] == 1} { return $r }
  }
  return ""
}

proc apply_saif {file period_ns} {
  read_saif -scope tb_crc_directed/dut $file
  set fh [open $file r]; set txt [read $fh]; close $fh
  if {![regexp {\(DURATION\s+([0-9.]+)\)} $txt -> dur_ps]} { error "no DURATION in $file" }
  set cycles [expr {$dur_ps / ($period_ns * 1000.0)}]
  set nets 0; set matched 0; set npins 0; set missed {}
  set re {\(\s*([^\s()]+)\s+\(T0 ([0-9]+)\)\s+\(T1 ([0-9]+)\)\s+\(TX [0-9]+\)\s+\(TC ([0-9]+)\)}
  foreach {- name t0 t1 tc} [regexp -all -inline $re $txt] {
    incr nets
    set net [find_net_by_name $name]
    if {$net eq ""} { if {[llength $missed] < 10} { lappend missed $name }; continue }
    set pins [get_pins -quiet -of_objects $net]
    if {[llength $pins] == 0} continue
    set tot [expr {double($t0 + $t1)}]
    set duty [expr {$tot > 0 ? $t1 / $tot : 0.5}]
    set act  [expr {$tc / $cycles}]
    set_power_activity -pins $pins -activity $act -duty $duty
    incr matched; incr npins [llength $pins]
  }
  puts [format "SAIF %s: %.0f clock cycles, %d nets in file, %d matched, %d pins annotated" \
        [file tail $file] $cycles $nets $matched $npins]
  if {[llength $missed]} { puts "  first unmatched names: $missed" }
}

puts "\n==================== workload: $w ===================="
if {$w ne "vectorless"} { apply_saif $here/saif_$w.saif $period_ns }
report_power
