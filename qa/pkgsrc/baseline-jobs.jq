# SPDX-License-Identifier: BSD-2-Clause
# Exact reviewed full job inventories; a green reduced run is not qualified.
def full19:
 ["build","Experimental BIOS USB installation (Atom N270, 2 GiB)",
  "GPT USB reinstall F (format home)","MBR USB reinstall R (preserve home)",
  "Clean USB to SATA installation","UEFI boot and primary installation",
  "BIOS boot and installation","USB display and keyboard",
  "UEFI secondary installation and moved disk","VirtIO block and network (modern)",
  "VirtIO block and network (legacy)","GPT USB reinstall R (preserve home)",
  "MBR USB reinstall F (format home, secondary disk)",
  "Installed SATA boot, POSIX and VM checks","Extended runtime and SMP",
  "Installed SATA display and keyboard","Package verified USB image",
  "Require each selected MINIX test lane","Package boot images"];
def full23:
 (full19 - ["UEFI boot and primary installation"]) +
 ["UEFI HDD boot","UEFI ISO boot and primary installation",
  "UEFI primary installed (ide)","UEFI primary installed (ahci)",
  "UEFI primary installed (guards)"];
def full25:
 full23 + ["VirtIO RNG, SCSI and 9P (modern)",
           "VirtIO RNG, SCSI and 9P (legacy)"];
def successful_i386:
 select(.name=="MINIX clean end-to-end build" and
        .status=="completed" and .conclusion=="success");
def check_job_inventory($r; $payload):
  if ($r.id|type)!="number" or ($r.head_sha|type)!="string" or
     ($r.head_sha|test("^[a-f0-9]{40}$")|not) then error("invalid run identity")
  elif ($payload.jobs|type)!="array" then error("invalid jobs payload")
  else $payload.jobs as $j |
    ($j|map(.name)) as $names |
    if ($j|length)==0 or (($payload.total_count // ($j|length)) != ($j|length)) or
       ($names|unique|length)!=($j|length) or
       ([$j[]|select(.run_id==$r.id and .status=="completed" and
         (.conclusion=="success" or .conclusion=="skipped") and
         ((.head_sha // $r.head_sha)==$r.head_sha))]|length)!=($j|length)
      then error("inconsistent or incomplete job metadata")
    elif (($names-full19)|length)!=0 and (($names-full25)|length)!=0
      then error("unreviewed i386 job inventory")
    elif ((($names|sort)==(full19|sort) or ($names|sort)==(full23|sort) or ($names|sort)==(full25|sort)) and
          ([$j[]|select(.conclusion=="success")]|length)==($j|length))
      then {state:"full",jobs:($j|length)}
    elif ([$j[]|select(.conclusion=="success")]|length)>0
      then {state:"reduced",jobs:($j|length)}
    else error("no successful job in successful run")
    end
  end;
