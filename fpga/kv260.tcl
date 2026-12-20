# Run from repository root with Vivado 2025.2.
set stage [lindex $argv 0]
if {$stage ni {validate route bit}} {error "Specify validate, route or bit"}
set out [file normalize build/kv260/${stage}_[clock seconds]]
puts "Run directory: $out"
file mkdir $out
create_project kv260 $out/project -part xck26-sfvc784-2LV-c
set_property board_part xilinx.com:kv260_som:part0:1.4 [current_project]
source fpga/sources.tcl
set_property include_dirs $includes [current_fileset]
set_property verilog_define $defines [current_fileset]
foreach inc $includes {
    set headers [glob -nocomplain -directory $inc *.svh */*.svh */*/*.svh]
    if {[llength $headers]} {add_files -norecurse $headers}
}
add_files -norecurse $sources
add_files -norecurse fpga/kv260_accel.v
set_property top kv260_accel [current_fileset]
update_compile_order -fileset sources_1
create_bd_design -dir $out system
proc ip {type name} {
    return [create_bd_cell -type ip -vlnv xilinx.com:ip:$type:* $name]
}
set ps [ip zynq_ultra_ps_e ps]
apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} $ps
set_property -dict [list CONFIG.PSU__USE__M_AXI_GP0 1 CONFIG.PSU__USE__M_AXI_GP1 0 \
    CONFIG.PSU__USE__S_AXI_GP2 1 CONFIG.PSU__SAXIGP2__DATA_WIDTH 128 \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ 100] $ps
puts "PL clock: [get_property CONFIG.FREQ_HZ [get_bd_pins ps/pl_clk0]]"
set clock_ip [ip clk_wiz pl_clock]
set_property -dict [list CONFIG.PRIM_SOURCE {No_buffer} CONFIG.CLKOUT1_REQUESTED_OUT_FREQ 150.000 CONFIG.RESET_TYPE ACTIVE_LOW] $clock_ip
connect_bd_net [get_bd_pins ps/pl_clk0] [get_bd_pins pl_clock/clk_in1]
connect_bd_net [get_bd_pins ps/pl_resetn0] [get_bd_pins pl_clock/resetn]
create_bd_cell -type module -reference kv260_accel accel
set rst [ip proc_sys_reset reset]
connect_bd_net [get_bd_pins ps/pl_resetn0] [get_bd_pins reset/ext_reset_in]
connect_bd_net [get_bd_pins pl_clock/locked] [get_bd_pins reset/dcm_locked]
connect_bd_net [get_bd_pins pl_clock/clk_out1] [get_bd_pins reset/slowest_sync_clk] [get_bd_pins accel/clk]
foreach pin [get_bd_pins ps/*aclk] {connect_bd_net [get_bd_pins pl_clock/clk_out1] $pin}
connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins accel/rst_n]
foreach {name master slave} {
    control ps/M_AXI_HPM0_FPD accel/S_AXI
    ddr accel/M_AXI ps/S_AXI_HP0_FPD
} {
    set sc [ip smartconnect $name]
    set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI 1] $sc
    if {$name ne "control"} {
        # Break ready/valid paths between each iDMA and its PS interconnect.
        set slice [ip axi_register_slice ${name}_slice]
        set_property -dict [list CONFIG.REG_AW 1 CONFIG.REG_W 1 CONFIG.REG_B 1 CONFIG.REG_AR 1 CONFIG.REG_R 1] $slice
        connect_bd_net [get_bd_pins pl_clock/clk_out1] [get_bd_pins $slice/aclk]
        connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins $slice/aresetn]
        connect_bd_intf_net [get_bd_intf_pins $master] [get_bd_intf_pins $slice/S_AXI]
        set master $slice/M_AXI
    }
    connect_bd_intf_net [get_bd_intf_pins $master] [get_bd_intf_pins $name/S00_AXI]
    connect_bd_intf_net [get_bd_intf_pins $name/M00_AXI] [get_bd_intf_pins $slave]
    connect_bd_net [get_bd_pins pl_clock/clk_out1] [get_bd_pins $name/aclk]
    connect_bd_net [get_bd_pins reset/peripheral_aresetn] [get_bd_pins $name/aresetn]
}
assign_bd_address -offset 0xA0000000 -range 64K -target_address_space [get_bd_addr_spaces ps/Data] [get_bd_addr_segs accel/S_AXI/*]
assign_bd_address -offset 0 -range 2G -target_address_space [get_bd_addr_spaces accel/M_AXI] [get_bd_addr_segs ps/SAXIGP2/*DDR_LOW*]
validate_bd_design
# Apply the exact 3:2 ratio after the PS reference frequency has propagated.
set_property -dict [list CONFIG.OVERRIDE_MMCM true CONFIG.MMCM_DIVCLK_DIVIDE 1 \
    CONFIG.MMCM_CLKFBOUT_MULT_F 12.000 CONFIG.MMCM_CLKOUT0_DIVIDE_F 8.000] $clock_ip
validate_bd_design
puts "MMCM: [get_property CONFIG.MMCM_CLKFBOUT_MULT_F $clock_ip] / [get_property CONFIG.MMCM_DIVCLK_DIVIDE $clock_ip] / [get_property CONFIG.MMCM_CLKOUT0_DIVIDE_F $clock_ip]"
set hz [get_property CONFIG.FREQ_HZ [get_bd_pins accel/clk]]
if {abs($hz - 150000000) > 5000 || [get_property CONFIG.C_EXT_RESET_HIGH $rst]} {
    error "Unexpected accelerator clock or reset polarity"
}
save_bd_design
set f [open $out/address.rpt w]
foreach space [get_bd_addr_spaces] {
    foreach seg [get_bd_addr_segs -of_objects $space] {
        puts $f "$space $seg [get_property OFFSET $seg] [get_property RANGE $seg]"
    }
}
close $f
puts "Fabric clock: [get_property CONFIG.FREQ_HZ [get_bd_pins pl_clock/clk_out1]] reset polarity: [get_property CONFIG.C_EXT_RESET_HIGH $rst]"
if {$stage eq "validate"} {exit}
set bd [get_files system.bd]
set_property synth_checkpoint_mode None $bd
generate_target all $bd
add_files -norecurse [make_wrapper -files $bd -top]
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1
synth_design -top system_wrapper -part xck26-sfvc784-2LV-c
write_checkpoint -force $out/synth.dcp
report_clocks -file $out/clocks.rpt
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force $out/routed.dcp
report_route_status -file $out/route_status.rpt
report_timing_summary -report_unconstrained -delay_type min_max -max_paths 10 -file $out/timing.rpt
report_cdc -file $out/cdc.rpt
report_utilization -hierarchical -file $out/util.rpt
report_drc -file $out/drc.rpt
report_power -file $out/power.rpt
if {$stage eq "bit"} {
    foreach delay {min max} {
        set path [get_timing_paths -delay_type $delay -max_paths 1]
        if {![llength $path] || [get_property SLACK $path] < 0} {error "Check $delay timing"}
    }
    write_bitstream -force $out/odin.bit
    write_hw_platform -fixed -force -file $out/odin.xsa
}
