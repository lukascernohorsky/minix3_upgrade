# Nativní souborové mmap AMD64: příprava a ověření

Výchozí CI [#127](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53194125403)
na commitu 345051450ccaa9e4208f2f607c804453b1ff417a dosáhlo v obou
IPC profilech přihlášení. Oba běhy však hlásí
`ARCHIVEQA_FILE_MMAP_FAILED_IO_WRITE` ještě před samotným mmap a
`ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE` po úspěšném streamovaném
porovnání obrazu. Příčina chyby cmp tedy není prokázána jako mmap.

Změna připravuje existující společnou cestu VM/VFS, nikoli náhradu
mapování souborů anonymní pamětí:

* Zachovat vlastnictví deskriptorů při kopírování mapování a poslední
  referenci. Rezervovat požadavek close před převzetím deskriptoru,
  vracet nepřevzaté duplikáty a zachovat FIFO pořadí FDIO/FDCLOSE.
  Ověřit oprávnění ke čtení před deduplikací.
* Odmítnout neplatné rozsahy souboru a předčasnou prealokaci, při selhání
  převzetí deskriptoru uklidit metadata. Zachovat úplnou 64bitovou adresu
  page faultu ve zprávě kernel/VM, beze změny pole i386. Ignorovat zprávy
  page fault, které nepocházejí od kernelu.
* Evidovat skutečné vnořené požadavky při recyklaci MFS cache a zápisu
  RAM disku uvnitř rozpracovaného I/O. Znovu použít stránku vlastněnou
  výhradně cache v omezeném prostoru MFS bez vytváření druhého živého
  mapování. Uklidit neúspěšné mapování cache, zachovat kontroly rámců a grantů.

Souborové mmap do uzavřeného nativního adresního prostoru nadále není
povoleno. AMD64 musí nejprve předat skutečný page fault z výjimky kernelu
se zachováním všech registrů, zprávou od kernelu a blokováním procesu
až do vyřízení VM. Neřešitelné chyby vyžadují produkční signalizaci PM.
Publikace a rušení mapování musí bezpečně evidovat sdílené stránky cache
jen ke čtení a soukromé COW stránky; dnešní evidence výhradních rámců
nestačí. Fork, exec, exit a munmap musí zachovat vlastnictví včetně
dosud neobsazených regionů a rollbacku. Zapisovatelné MAP_SHARED se
nesmí povolit bez koherence a zápisu zpět.

Hostitelské testy: `test_vm_vfs_request_state.sh` (obě šířky IPC, běžný
běh i UBSan, skutečné pole zprávy o page faultu) a
`test_amd64_mfs_grant_direction.sh`. Nenahrazují nativní spuštění
`test_amd64_file_mmap.c` v QEMU. Ověřit IPC56 i IPC120: čtení, posuny,
uzavření deskriptoru před přístupem, soukromý zápis, fork/exec/exit,
munmap, neplatné vstupy a úklid prostředků. Zachovat regresi i386.
Úplný obraz MFS, cmp/fsck a instalace na SATA zůstávají samostatnými
podmínkami přijetí. Do master/stable nezačleňovat před ověřením celé
instalace a opakovaného bootu z disku.
