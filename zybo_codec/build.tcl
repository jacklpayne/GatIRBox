# From this folder: vivado -mode batch -source build.tcl

file mkdir build
read_verilog -sv rtl/ir_pkg.sv
read_verilog -sv [lsearch -all -inline -not [glob rtl/*.sv] rtl/ir_pkg.sv]
read_mem {ir/stage1.mem ir/stage2.mem}
read_xdc zybo_codec.xdc

synth_design -top zybo_codec_top -part xc7z010clg400-1
opt_design
place_design
route_design
report_timing_summary -file build/timing.rpt
write_bitstream -force build/zybo_codec.bit
