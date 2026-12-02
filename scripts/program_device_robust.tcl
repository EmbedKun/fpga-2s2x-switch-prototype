# Usage: vivado -mode batch -source program_device_robust.tcl -tclargs \
#        <hw_server_url> <bit_file> <ltx_file>
set hw_url   [lindex $argv 0]
set bit_file [file normalize [lindex $argv 1]]
set ltx_file [file normalize [lindex $argv 2]]
open_hw_manager
if {[catch {connect_hw_server -url $hw_url -allow_non_jtag} connect_error]} {
  # Vivado 2020.2 sometimes returns 44-494 while still registering the server
  # and its inactive cable object.  Keep the session alive so the target can
  # be refreshed and its TCK reduced before opening it.
  puts "CONNECT_WARNING $connect_error"
}
# Digilent target discovery is occasionally asynchronous after a USB reset.
# Refresh and retry the explicit target instead of calling open_hw_target with
# no object immediately, which can incorrectly report the cable as locked.
set target {}
for {set attempt 0} {$attempt < 12 && $target eq {}} {incr attempt} {
  after 1500
  catch {refresh_hw_server [get_hw_servers $hw_url]}
  set targets [get_hw_targets -quiet]
  if {[llength $targets] > 0} {set target [lindex $targets 0]}
}
if {$target eq {}} {error "no JTAG target found at $hw_url"}
puts "OPEN_TARGET $target"
catch {set_property PARAM.FREQUENCY 10000000 $target}
open_hw_target $target
set devices [get_hw_devices -quiet xcvu29p_0]
if {[llength $devices] != 1} {
  error "expected one xcvu29p_0, found [llength $devices]: $devices"
}
set dev [lindex $devices 0]
set_property PROGRAM.FILE $bit_file $dev
if {[file exists $ltx_file] && [file size $ltx_file] > 0} {
  set_property PROBES.FILE $ltx_file $dev
} else {
  set_property PROBES.FILE {} $dev
}
program_hw_devices $dev
refresh_hw_device $dev
puts "DEVICE [get_property NAME $dev] PROGRAMMED [get_property PROGRAM.FILE $dev]"
puts "ILA_COUNT [llength [get_hw_ilas -quiet -of_objects $dev]]"
close_hw_target $target
disconnect_hw_server
close_hw_manager
