# Actual ordering: initial inventory, real fork delivered, inventory
# revalidated, detached clone verified/released, explicit VM refusal.
# Repeated identical inventory counts are expected, not a malformed number.
function reject() { bad=1; exit 1 }
/^NATIVE: RS DIAGNOSTIC VM: native INIT region inventory verified \([1-9][0-9]* pages, [1-9][0-9]* regions\)$/ {
    count=$0
    sub(/^.*verified \(/,"",count)
    sub(/ pages, [1-9][0-9]* regions\)$/,"",count)
    region=$0
    sub(/^.* pages, /,"",region)
    sub(/ regions\)$/,"",region)
    n++
    if (n==1 && !fork) { pages=count; regions=region }
    else if (n!=2 || !fork || cloned || count!=pages || region!=regions) reject()
    next
}
/^NATIVE: REAL INIT VM FORK REQUEST DELIVERED$/ {
    if (fork || n!=1) reject()
    fork=1
    next
}
/^NATIVE: RS DIAGNOSTIC VM: native INIT detached fork clone verified and released \([1-9][0-9]* pages\)$/ {
    count=$0
    sub(/^.*released \(/,"",count)
    sub(/ pages\)$/,"",count)
    if (!fork || n!=2 || cloned || count!=pages) reject()
    cloned=1
    next
}
/^NATIVE: REAL INIT VM FORK UNSUPPORTED REPLY$/ {
    if (!cloned || refused) reject()
    refused=1
}
END {
    if (bad || n!=2 || !fork || !cloned || !refused) exit 1
    print "PASS: actual detached INIT clone released " pages " independently owned pages"
}
