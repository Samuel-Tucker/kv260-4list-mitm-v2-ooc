# Build KV260 Track B Engine 2 v2: Autonomous 12-Lane GQ-SS + 4-Way Bitmap-Skip 4-List MITM
# Direct in-process synth_design -> opt -> place -> phys_opt -> route -> DRC -> write_bitstream
# Target: 166.667 MHz (6.000 ns = exact K26 IOPLL 1000/6 divider), MAXIGP2 = 128-bit (K26-BootFW-01.02)
set script_dir [file dirname [file normalize [info script]]]
set build_dir  [file normalize "$script_dir/build"]
file delete -force $build_dir
file mkdir $build_dir

create_project -force kv260_4list_mitm_v2 $build_dir -part xck26-sfvc784-2LV-c
set_property XPM_LIBRARIES {XPM_CDC XPM_MEMORY} [current_project]

add_files -norecurse "$script_dir/kv260_4list_mitm_v2.sv"
add_files -norecurse "$script_dir/kv260_4list_engine_v2.sv"
add_files -norecurse "$script_dir/kv260_4list_axi_top_v2.v"
update_compile_order -fileset sources_1

create_bd_design "design_1"

# CRITICAL: MAXIGP2 MUST be 128-bit for K26-BootFW-01.02!
create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e:* ps_0
set_property -dict [list \
    CONFIG.PSU__USE__M_AXI_GP0 {0} \
    CONFIG.PSU__USE__M_AXI_GP1 {0} \
    CONFIG.PSU__USE__M_AXI_GP2 {1} \
    CONFIG.PSU__MAXIGP2__DATA_WIDTH {128} \
    CONFIG.PSU__FPGA_PL0_ENABLE {1} \
    CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ {178} \
    CONFIG.PSU__NUM_FABRIC_RESETS {1} \
] [get_bd_cells ps_0]

create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:* rst_0
create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:* smc_0
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1}] [get_bd_cells smc_0]

create_bd_cell -type module -reference kv260_4list_axi_top_v2 core_0

connect_bd_net [get_bd_pins ps_0/pl_clk0] \
    [get_bd_pins ps_0/maxihpm0_lpd_aclk] \
    [get_bd_pins rst_0/slowest_sync_clk] \
    [get_bd_pins smc_0/aclk] \
    [get_bd_pins core_0/s_axi_aclk]

connect_bd_net [get_bd_pins ps_0/pl_resetn0] [get_bd_pins rst_0/ext_reset_in]
connect_bd_net [get_bd_pins rst_0/peripheral_aresetn] \
    [get_bd_pins smc_0/aresetn] \
    [get_bd_pins core_0/s_axi_aresetn]

connect_bd_intf_net [get_bd_intf_pins ps_0/M_AXI_HPM0_LPD] [get_bd_intf_pins smc_0/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins smc_0/M00_AXI] [get_bd_intf_pins core_0/s_axi]

assign_bd_address -target_address_space /ps_0/Data [get_bd_addr_segs core_0/s_axi/reg0] -force
set_property offset 0x80000000 [get_bd_addr_segs {ps_0/Data/SEG_core_0_reg0}]
set_property range  4K         [get_bd_addr_segs {ps_0/Data/SEG_core_0_reg0}]

validate_bd_design
save_bd_design
set_property synth_checkpoint_mode None [get_files "$build_dir/kv260_4list_mitm_v2.srcs/sources_1/bd/design_1/design_1.bd"]
generate_target all [get_files "$build_dir/kv260_4list_mitm_v2.srcs/sources_1/bd/design_1/design_1.bd"]

make_wrapper -files [get_files "$build_dir/kv260_4list_mitm_v2.srcs/sources_1/bd/design_1/design_1.bd"] -top
add_files -norecurse "$build_dir/kv260_4list_mitm_v2.gen/sources_1/bd/design_1/hdl/design_1_wrapper.v"
set_property top design_1_wrapper [current_fileset]
update_compile_order -fileset sources_1

# Direct in-process flow (avoids Vivado 2025.2 Docker vrs/ISEWrap helper deadlock!)
set_param general.maxThreads 1
set_param synth.maxThreads 1
set_param synth.elaboration.rodinMoreOptions {rt::set_parameter enableParallelHelperSpawn false}
synth_design -top design_1_wrapper -part xck26-sfvc784-2LV-c

set_param general.maxThreads 8
opt_design
place_design
phys_opt_design
route_design
phys_opt_design

report_timing_summary -file "$build_dir/timing_summary.rpt"
report_utilization    -file "$build_dir/utilization.rpt"
report_drc            -file "$build_dir/drc.rpt"
report_power          -file "$build_dir/power.rpt"

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "FULL_BITSTREAM_TIMING: WNS=${wns}ns WHS=${whs}ns"

if {$wns < 0.0} {
    puts "ERROR: Negative WNS (${wns} ns) — refusing to write bitstream!"
    exit 2
}

write_bitstream -force "$build_dir/kv260-4list-mitm-v2.bit"
puts "BITSTREAM_OK: $build_dir/kv260-4list-mitm-v2.bit"
close_project
