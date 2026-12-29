# Ověření nativního AMD64 runcom

[English](AMD64-RUNCOM-CI.md)

Samostatná operace `amd64-runcom` vytvoří nové SDK, nativní jádro a
služby MINIXu a spustí zkoušku startu v QEMU/OVMF. Nejde o potvrzení
úplného vydání, instalace nebo interaktivního přihlášení.

Na podporovaném hostiteli je potřeba C překladač, linker, m4, QEMU,
OVMF 4 MiB a vývojová knihovna crypt. FreeBSD vyžaduje minimálně
15.2-RELEASE. Zvolte výstupní adresář mimo zdrojový strom:

```sh
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-56 -V MINIX_IPC_PAYLOAD=56 amd64-runcom
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-120 -V MINIX_IPC_PAYLOAD=120 amd64-runcom
```

Každý profil má oddělený výstup. Samostatný workflow GitHub Actions
ověřuje obě varianty na Ubuntu 24.04, nezastaví druhý test při selhání
prvního a spouští se jen na výslovně zvolené větvi
`tests/amd64-runcom-*` nebo ručně. Workflow pro vydání i386 se nemění.
Chyby zkoušky startu se nesmějí ignorovat a původní kontrola připravenosti
plného vydání zůstává zachována. Úspěch tohoto testu zatím nepotvrzuje
úplné přihlášení ani instalaci.
