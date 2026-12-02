set root [file normalize [file join [file dirname [info script]] ..]]
set out [file join $root ip_fifo_compat]
file mkdir $out
create_project fifo_compat_gen [file join $out project] -part xcvu29p-fsga2577-2L-e -force
set_property target_language Verilog [current_project]
set_property ip_output_repo [file join $out ip] [current_project]

proc make_fifo {name width depth prog_full count_width} {
  create_ip -name fifo_generator -vendor xilinx.com -library ip -version 13.2 -module_name $name
  set_property -dict [list \
    CONFIG.INTERFACE_TYPE {Native} \
    CONFIG.Fifo_Implementation {Independent_Clocks_Block_RAM} \
    CONFIG.Input_Data_Width $width CONFIG.Input_Depth $depth \
    CONFIG.Output_Data_Width $width CONFIG.Output_Depth $depth \
    CONFIG.Performance_Options {First_Word_Fall_Through} \
    CONFIG.Reset_Type {Asynchronous_Reset} \
    CONFIG.Enable_Reset_Synchronization {true} \
    CONFIG.Overflow_Flag {true} CONFIG.Underflow_Flag {true} \
    CONFIG.Valid_Flag {true} CONFIG.Write_Acknowledge_Flag {true} \
    CONFIG.Programmable_Full_Type {Single_Programmable_Full_Threshold_Constant} \
    CONFIG.Full_Threshold_Assert_Value $prog_full \
    CONFIG.Write_Data_Count {true} CONFIG.Write_Data_Count_Width $count_width \
    CONFIG.Read_Data_Count {true} CONFIG.Read_Data_Count_Width $count_width] [get_ips $name]
  generate_target all [get_ips $name]
  synth_ip [get_ips $name]
  puts "FIFO_COMPAT_IP_OK name=$name width=$width depth=$depth"
}

make_fifo fifo144x1024 144 1024 512 10
make_fifo fifo144x2048 144 2048 1024 11
make_fifo fifo144x4096 144 4096 3072 12
make_fifo fifo144x8192 144 8192 7168 13
make_fifo fifo149x512 149 512 504 9
make_fifo fifo149x2048 149 2048 2040 11
puts "CREATE_FIFO_COMPAT_IPS_OK out=$out"
close_project
