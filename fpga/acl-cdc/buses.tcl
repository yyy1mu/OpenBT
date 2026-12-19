set buses {{BR_RADIO_AXI_0/inst/guard task_id id_meta 32} {mode_cdc/inst held value_meta 3} {mode_cdc/inst reply reply_meta 2}}

foreach b $buses {
 lassign $b scope a z width
 set src [get_cells -hier -filter "NAME =~ system_i/$scope/${a}_reg* && IS_SEQUENTIAL"]
 set dst [get_cells -hier -filter "NAME =~ system_i/$scope/${z}_reg* && IS_SEQUENTIAL"]
 set paths [get_timing_paths -from $src -to $dst -max_paths $width -nworst 1]
 foreach n [list $src $dst $paths] {if {[llength $n]!=$width} {error "coverage $a [llength $n]"}}
 set seen {}
 foreach p $paths {
  set start [get_property STARTPOINT_PIN $p]
  set end [get_property ENDPOINT_PIN $p]
  set req [get_property REQUIREMENT $p]
  if {$req eq ""} {report_property $p}
  if {![regexp {\[([0-9]+)\]/C$} $start _ i] || $i >= $width || $end ne [format {system_i/%s/%s_reg[%d]/D} $scope $z $i] || $req<=0 || $req>4.070} {error "path $start $end $req"}
  lappend seen $i
  puts "BIT $start $end $req"
 }
 if {[llength [lsort -unique $seen]]!=$width} {error "duplicate $a"}
}
write_xdc -force $out/effective.xdc
set f [open $out/effective.xdc];set lines [split [read $f] "\n"];close $f
foreach b $buses {
 lassign $b scope a z width
 if {![llength [lsearch -all -glob $lines "set_bus_skew *${a}_reg*${z}_reg* 4.000"]]} {error "missing skew $a"}
}
puts BUS_CHECK_PASS
