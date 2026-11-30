# From this folder: vivado -mode batch -source build.tcl

file mkdir build
read_verilog -sv {../rtl/ir_pkg.sv ../rtl/spi_rx.sv spi_test.sv}
read_xdc spi_test.xdc

synth_design -top spi_test -part xc7z010clg400-1
opt_design
place_design
route_design
report_timing_summary -file build/timing.rpt
write_bitstream -force build/spi_test.bit
