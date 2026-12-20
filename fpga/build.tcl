lassign $argv top stage
if {$top ne "kv260_accel" || $stage ni {rtl synth route}} {
    error "Use -tclargs kv260_accel rtl|synth|route"
}
file mkdir build
source fpga/sources.tcl
read_verilog -sv $sources
read_verilog fpga/kv260_accel.v
set opts [list -top $top -mode out_of_context -part xck26-sfvc784-2LV-c -include_dirs $includes]
foreach def $defines {lappend opts -verilog_define $def}
if {$stage eq "rtl"} {
    synth_design -rtl {*}$opts
} else {
    read_xdc fpga/clock.xdc
    synth_design {*}$opts
    set out build
    if {$stage eq "route"} {
        set out build/${top}_route
        file mkdir $out
    }
    report_utilization -file $out/${top}_util.rpt
    report_timing_summary -file $out/${top}_timing.rpt
    if {$stage eq "route"} {
        # Model a global clock source for this standalone block, not a PS pin.
        set_property HD.CLK_SRC BUFGCE_X0Y0 [get_ports clk]
        write_checkpoint -force $out/synth.dcp
        opt_design
        place_design
        phys_opt_design
        report_timing_summary -file $out/placed_timing.rpt
        route_design
        write_checkpoint -force $out/routed.dcp
        report_route_status -file $out/route_status.rpt
        report_timing_summary -delay_type min_max -max_paths 10 -file $out/routed_timing.rpt
        report_utilization -file $out/routed_util.rpt
        report_drc -file $out/routed_drc.rpt
        report_power -file $out/routed_power.rpt
    }
}
