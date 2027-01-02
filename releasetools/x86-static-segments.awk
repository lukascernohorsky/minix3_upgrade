# Common readelf -lW contract for linked static x86 applications/services.
# Kernel and firmware images use their own explicit loader/stack policy.
$1=="INTERP" || $1=="DYNAMIC" { bad=1 }
$1=="LOAD" || $1=="GNU_STACK" {
    flags=""
    for (i=7; i<NF; i++) flags=flags $i
    if ($1=="LOAD") {
        loads++
        if (flags ~ /W/ && flags ~ /E/) bad=1
    } else {
        stacks++
        if (flags!="RW") bad=1
    }
}
END { exit bad || loads<2 || stacks!=1 }
