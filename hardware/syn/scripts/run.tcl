# ============================================================
# Basic setup
# ============================================================

source ../lib/lib.tcl

set DESIGN_NAME core_top
set TAG         justrun

# Limit CPU usage
set_host_options -max_cores 4

# Define WORK library
define_design_lib WORK -path ../work/WORK

# Output directory
set RESULT_DIR  ../out/${TAG}
if {![file exists $RESULT_DIR]} {
    file mkdir $RESULT_DIR
}

# ============================================================
# Library setup
# ============================================================

set_app_var search_path $SEARCH_PATH
set_app_var target_library $TARGET_LIBRARY
set_app_var link_library "* $TARGET_LIBRARY"

# Enable SystemVerilog interface support
set hdlin_enable_sv_interface true

# ============================================================
# Read filelist (robust method)
# ============================================================

set FILELIST "../in/filelist.f"

if {![file exists $FILELIST]} {
    echo "ERROR: filelist.f not found at $FILELIST"
    exit
}

set fp [open $FILELIST r]
set file_data [read $fp]
close $fp

set file_list [split $file_data "\n"]

# Parse filelist
set rtl_files {}
set incdirs {}

foreach f $file_list {
    set f_trim [string trim $f]

    if {$f_trim == ""} {
        continue
    }

    # Handle +incdir+
    if {[string match "+incdir+*" $f_trim]} {
        set dir [string range $f_trim 8 end]
        lappend incdirs $dir
    } else {
        lappend rtl_files $f_trim
    }
}

# Apply include directories
if {[llength $incdirs] > 0} {
    set_app_var hdlin_include_dirs $incdirs
    set search_path [concat $search_path $incdirs]
}

echo "INFO: RTL file count = [llength $rtl_files]"
echo "INFO: Include dirs   = $incdirs"

# ============================================================
# Read RTL
# ============================================================

if {[llength $rtl_files] == 0} {
    echo "ERROR: No RTL files found!"
    exit
}
echo "INFO: Running analyze on[llength $rtl_files] files..."

set hdlin_infer_ram false

analyze -format sverilog $rtl_files
elaborate $DESIGN_NAME

current_design $DESIGN_NAME
link

# ============================================================
# Save pre-compile design
# ============================================================

write_file -hierarchy -format ddc \
    -output ${RESULT_DIR}/${DESIGN_NAME}.precompile.ddc

write_file -hierarchy -format sverilog \
    -output ${RESULT_DIR}/${DESIGN_NAME}.precompile.v

# ============================================================
# Timing constraints (basic but necessary)
# ============================================================

# Create clock (100 MHz)
create_clock -period 10.0 [get_ports clk_i]

# Set clock uncertainty
set_clock_uncertainty 0.2 [get_clocks clk_i]

# Set input/output delays (relative to clock)
set_input_delay  1.0 -clock clk_i [all_inputs]
set_output_delay 1.0 -clock clk_i [all_outputs]

# ============================================================
# Compile
# ============================================================

compile_ultra

# ============================================================
# Save post-compile results
# ============================================================

write_file -hierarchy -format verilog \
    -output ${RESULT_DIR}/${DESIGN_NAME}.postcompile.v

write_file -hierarchy -format ddc \
    -output ${RESULT_DIR}/${DESIGN_NAME}.postcompile.ddc

# Rename signals to Verilog-friendly names
change_names -rules verilog -hierarchy

write_file -hierarchy -format verilog \
    -output ${RESULT_DIR}/${DESIGN_NAME}.mapped.v

write_file -hierarchy -format ddc \
    -output ${RESULT_DIR}/${DESIGN_NAME}.mapped.ddc

# ============================================================
# Reports
# ============================================================

report_timing  > ${RESULT_DIR}/${DESIGN_NAME}.timing.rpt
report_area    > ${RESULT_DIR}/${DESIGN_NAME}.area.rpt
report_power   > ${RESULT_DIR}/${DESIGN_NAME}.power.rpt

# Optional debug reports
report_qor     > ${RESULT_DIR}/${DESIGN_NAME}.qor.rpt
report_clock   > ${RESULT_DIR}/${DESIGN_NAME}.clock.rpt

# ============================================================
# Exit
# ============================================================

exit
