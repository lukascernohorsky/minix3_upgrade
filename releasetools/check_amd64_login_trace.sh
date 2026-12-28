#!/bin/sh
# Offline validator for a filtered, trusted QEMU observer stream. Serial
# output alone cannot establish PID, execution privilege or VFS completions.
set -eu
[ "$#" -eq 3 ] || { echo "usage: $0 UNSTRIPPED_DIRECTORY TRACE rc|console|login" >&2; exit 2; }
export LC_ALL=C
case $3 in rc) stop=15;;console) stop=20;;login) stop=33;;*) exit 2;;esac
grep -Ex 'ELF64 IPC(56|120)' "$1/profile" >/dev/null
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for app in sh rcorder getty login; do
    "${NM:-nm}" -P "$1/$app.elf" > "$work/$app"
    names="_start main"
    case $app in sh) names="$names parsecmd";;login) names="$names __bcrypt";;esac
    for name in $names; do
        awk -v sym="$name" -v app="$app" '$1==sym && $2=="T" {n++; print app,sym,tolower($3)}
            END {exit n!=1}' "$work/$app" >> "$work/addresses"
    done
done
awk -v stop="$stop" '
NR==FNR {addr[$1,$2]=$3; next}
function bad(){failed=1; print "unexpected login evidence at trace line " FNR; exit 1}
function pc(app,name){return $4=="user-pc" && $5==addr[app,name] && $6=="3"}
function io(op,path){return $4==op "-done" && $5==path && $6~/^[1-9][0-9]*$/}
function execok(path){return $4=="exec-commit" && $5==path && $3>generation}
FNR==1 {if(NF!=2 || $1!="QEMU" || $2!="amd64")bad();next}
{
    if(NF!=6 || $1 !~ /^[1-9][0-9]*$/ || $1<=seq || $2 !~ /^[1-9][0-9]*$/ ||
       $2<2 || $3 !~ /^[1-9][0-9]*$/ || ++step>stop)bad()
    seq=$1
    if(step==1 && execok("/bin/sh") && $6==1) {rc=$2; rgen=$3}
    else if(step==6 && execok("/sbin/rcorder") && $2!=rc && $6==rc) {
        # Last field here is the observed rc ancestor, including subshells.
    }
    else if(step==10 && execok("/bin/sh") && $2!=rc && $6==rc) {}
    else if(step==15 && $2==rc && $3==rgen && $4=="exit" && $5=="normal" && $6=="0")next
    else if(step==16 && execok("/usr/libexec/getty") && $6==1) {}
    else if(step==21 && execok("/usr/bin/login") && $2==pid && $6=="-p") {}
    else if(step==27 && execok("/bin/sh") && $2==pid && $6=="-sh") {}
    else {
        if($2!=pid || $3!=generation)bad()
        if((step==2 || step==28) && pc("sh","_start"))next
        if((step==3 || step==29) && pc("sh","main"))next
        if(step==4 && io("read","/etc/rc"))next
        if(step==5 && pc("sh","parsecmd"))next
        if(step==7 && pc("rcorder","main"))next
        if(step==8 && io("read","/etc/rc.d/minixrc"))next
        if(step==9 && $4=="exit" && $5=="normal" && $6=="0")next
        if(step==11 && pc("sh","main"))next
        if(step==12 && io("read","/etc/rc.minix"))next
        if(step==13 && pc("sh","parsecmd"))next
        if(step==14 && $4=="exit" && $5=="normal" && $6=="0")next
        if(step==17 && pc("getty","_start"))next
        if(step==18 && pc("getty","main"))next
        if(step==19 && io("write","/dev/console"))next
        if(step==20 && io("read","/dev/console"))next
        if(step==22 && pc("login","_start"))next
        if(step==23 && pc("login","main"))next
        if(step==24 && io("read","/etc/spwd.db"))next
        if(step==25 && pc("login","__bcrypt"))next
        if((step==26 || step==30) && $4=="credentials" && $5=="1001" && $6=="1001")next
        if(step==31 && $4=="console-challenge" && $5~/^[1-9][0-9]*$/ && length($5)==6 && $6=="/dev/console") {nonce=$5;next}
        if(step==32 && io("read","/dev/console"))next
        if(step==33 && $4=="console-answer" && $5~/^[1-9][0-9]*$/ && $5==nonce+17 && $6=="/dev/console")next
        bad()
    }
    pid=$2;generation=$3
}
END{if(failed || step!=stop)exit 1;print "PASS: correlated observer records through step " stop}
' "$work/addresses" "$2"
