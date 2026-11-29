## Zybo Z7-10 pins, from Digilent's Zybo-Z7-Master.xdc

set_property -dict {PACKAGE_PIN K17 IOSTANDARD LVCMOS33} [get_ports sysclk]
create_clock -name sys_clk_pin -period 8.00 [get_ports sysclk]

set_property -dict {PACKAGE_PIN M14 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN M15 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN G14 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN D18 IOSTANDARD LVCMOS33} [get_ports {led[3]}]

## SPI from the Pico on Pmod JE (JE5 = GND). JE3 (J15) is wired but unused.
## CS is pulled up so a disconnected Pico looks idle.
set_property -dict {PACKAGE_PIN V12 IOSTANDARD LVCMOS33 PULLUP true} [get_ports spi_cs_n] ;# JE1
set_property -dict {PACKAGE_PIN W16 IOSTANDARD LVCMOS33} [get_ports spi_mosi]             ;# JE2
set_property -dict {PACKAGE_PIN H15 IOSTANDARD LVCMOS33} [get_ports spi_sck]              ;# JE4

## SPI is oversampled through synchronizers in spi_rx; LEDs are slow
set_false_path -from [get_ports {spi_cs_n spi_mosi spi_sck}]
set_false_path -to   [get_ports {led[*]}]

set_property CFGBVS VCCO        [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
