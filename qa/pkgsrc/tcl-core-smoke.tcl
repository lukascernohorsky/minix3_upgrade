# Actual installed core interpreter test. No Tk, external tools or network.
if {$argc != 1} {error "usage: tcl-core-smoke.tcl PREFIX"}
set prefix [lindex $argv 0]
proc require {condition message} {
    if {![uplevel 1 [list expr $condition]]} {error $message}
}
require {[info patchlevel] eq "8.6.18"} "wrong Tcl patchlevel"
require {[info library] eq [file join $prefix lib tcl8.6]} "not the staged library"
require {![info exists tcl_platform(threaded)] || !$tcl_platform(threaded)} "not the selected core thread profile"
require {[package require TclOO] eq "1.1.0"} "TclOO missing"
oo::class create QaCounter {method value {} {return 42}}
set obj [QaCounter new]
require {[$obj value] == 42} "TclOO method failed"
$obj destroy
QaCounter destroy
set data [encoding convertto utf-8 "Tcl \u010d"]
require {[binary encode hex $data] eq "54636c20c48d"} "UTF-8 conversion failed"
require {[zlib decompress [zlib compress $data]] eq $data} "zlib roundtrip failed"
set path [file join [pwd] tcl-core-smoke.bin]
set out [open $path {WRONLY CREAT EXCL}]
fconfigure $out -translation binary
puts -nonewline $out $data
close $out
set in [open $path rb]
set readback [read $in]
close $in
file delete $path
require {$readback eq $data && ![file exists $path]} "file roundtrip failed"
set fired 0
after 1 {set fired 1}
vwait fired
require {$fired == 1} "timer failed"
puts "TCL_CORE_INTERPRETER_OK 8.6.18"
