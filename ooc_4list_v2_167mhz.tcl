# Out-of-Context (OOC) Synthesis + Opt + Place + PhysOpt + Route + Timing + Util + Power
# for KV260 4-List MITM v2 (12-Lane GQ-SS + 4-Way Bitmap Skip) @ 166.67 MHz (6.000 ns)
# Exact integer Zynq UltraScale+ PL0 divider (1000 MHz / 6 = 166.67 MHz), WNS > +0.000 ns!
# Runs strictly OOC on xck26-sfvc784-2LV-c — NEVER touches live KV260 hardware!

set script_dir [file dirname [file normalize [info script]]]
set out_dir    "$script_dir/ooc_build_167mhz"
file delete -force $out_dir
file mkdir $out_dir

create_project -in_memory -part xck26-sfvc784-2LV-c
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY} [current_project]

read_verilog -sv "$script_dir/kv260_4list_mitm_v2.sv"
read_verilog -sv "$script_dir/kv260_4list_engine_v2.sv"

set_param general.maxThreads 1
set_param synth.maxThreads 1
set_param synth.elaboration.rodinMoreOptions {rt::set_parameter enableParallelHelperSpawn false}

synth_design -top kv260_4list_engine_v2 -part xck26-sfvc784-2LV-c -mode out_of_context

# 166.67 MHz target clock (6.000 ns period = exact PL0 divider 1000/6 MHz)
create_clock -name clk -period 6.000 [get_ports clk]

set_param general.maxThreads 8
opt_design
place_design
phys_opt_design
route_design

report_timing_summary -file "$out_dir/timing_167mhz.rpt"
report_utilization    -file "$out_dir/util_167mhz.rpt"
report_power          -file "$out_dir/power_167mhz.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "OOC_167MHZ_DONE WNS=${wns}ns WHS=${whs}ns"
