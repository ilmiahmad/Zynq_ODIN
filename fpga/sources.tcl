set includes {}
set defines {}
set sources {}
foreach manifest {build/idma.f rtl/dma.f rtl/files.f} {
    set f [open $manifest]
    while {[gets $f line] >= 0} {
        if {[regexp {^\+incdir\+(.+)} $line -> inc]} {
            lappend includes $inc
        } elseif {[regexp {^\+define\+(.+)} $line -> def]} {
            lappend defines $def
        } elseif {$line ne ""} {lappend sources $line}
    }
    close $f
}
