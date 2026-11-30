# Build the ball and beam design (top BBa) for the original Nexys 4 (xc7a100tcsg324-1).
# Run from the FinalProject folder:
#   vivado -mode batch -source scripts/build_nexys4.tcl
# Everything Vivado makes goes into build/, the bitstream ends up at build/BBa.bit.
set root [file normalize [file dirname [info script]]/..]
set out  "$root/build"
set part xc7a100tcsg324-1
file mkdir $out "$out/ip"
cd $out

create_project -in_memory -part $part

# 25.2 MHz pixel clock for the VGA screen, made fresh so it matches your Vivado version
create_ip -name clk_wiz -vendor xilinx.com -library ip -module_name clk_wiz_0 -dir "$out/ip"
set_property -dict [list \
    CONFIG.PRIM_IN_FREQ {100.000} \
    CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {25.2} \
    CONFIG.USE_RESET {true} \
    CONFIG.RESET_TYPE {ACTIVE_HIGH} \
    CONFIG.USE_LOCKED {true}] [get_ips clk_wiz_0]
generate_target all [get_ips clk_wiz_0]
synth_ip [get_ips clk_wiz_0]

read_verilog [list "$root/src/bba.v" "$root/src/uart.v" "$root/src/font_rom.v"]
read_verilog -sv "$root/src/vga_display.sv"
add_files "$root/src/font_data.hex"
file copy -force "$root/src/font_data.hex" "$out/font_data.hex"
read_xdc [list "$root/constraints/BBa_Nexys4.xdc" "$root/constraints/vga_cdc.xdc"]

synth_design -top BBa -part $part -include_dirs [list "$root/src"]
opt_design
place_design
route_design
report_timing_summary -file "$out/timing_summary.txt"
write_bitstream -force "$out/BBa.bit"
puts "BITSTREAM: $out/BBa.bit"
