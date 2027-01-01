# Gowin 1.9.12 runs this before synthesis. There is no equivalent post-PNR hook.
# Invalidate only our own secondary output, even on hosts without Python.
proc pomo_arm_lp {project} {
    set impl [file join $project impl]
    file delete -force [file join $impl .pomo-dae2-job]
    file delete -force [file join $impl pnr Pomo-DAE2.fs]
    file delete -force [file join $impl pnr Pomo-LP.fs]
    file delete -force [file join $impl Pomo-LP.log]
    set py [auto_execok python]
    if {![llength $py]} {set py [auto_execok python3]}
    if {![llength $py]} {
        puts "Pomo: Python 3 unavailable. CKV checks skipped. Building only the original Pomo.fs."
        return
    }
    set checker [file join $project scripts build check_gate.py]
    if {[catch {exec {*}$py -E -s -B $checker 2>@1} result]} {
        error "Pomo panel timing check failed: $result"
    }
    puts $result
    set job [file join $project experiments dae2 ide_build.py]
    if {[catch {exec {*}$py -E -s -B $job --arm 2>@1} result]} {
        puts "Pomo: LP generation disabled: $result"
    } else {
        puts $result
    }
}
pomo_arm_lp [file normalize [file join [file dirname [info script]] ../..]]
rename pomo_arm_lp {}
