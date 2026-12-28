# Omezená nativní diagnostika zásobníků AMD64

Navazuje na #553. Skutečné produkční implementace `util_stacktrace` a
`proc_stacktrace` snižují v obou IPC profilech počet relokovatelných importů
z 26 na 24; dva z nich jsou symboly finálního linker skriptu.

Průchod rámců používá 64bitové adresy, ohraničení jednoho známého zásobníku,
rostoucí zarovnané ukazatele, očekávaný rozsah adres a nejvýše 32 rámců.
Zásobník zavaděče se registruje až po úspěšné existující validaci handoffu.
Rozpoznávají se také nativní zásobníky ring 0 a nouzové zásobníky.
Mezi zásobníky se nepřechází. Při budoucím uvolnění zásobníku zavaděče
je nutné zrušit i jeho registraci. Chybějící rámce se nepředstírají.

Pro uživatelský proces se využívá uložený nativní kontext a stávající
kontrolované `data_copy`. Nepřidává se oprávnění k paměti ani žádné
výjimky z kontroly. Odmítnuté čtení ukončí diagnostiku s informací
o nedostupném zásobníku.

Oba profily 56/120 prošly skutečnou kompilací a relokovatelným linkem
jádra, kontrolou 20členného archivu NBMake, 11 kontrolami průchodu
syntetických rámců i stávajícími kontrolami plánovače. Skutečný
pre-entry test v obou profilech ověřuje zveřejnění přesných hranic až
po úspěšné validaci handoffu a odmítnutí adres mimo ně.

Nejde o ověření nativního bootu ani úplného linku. Brána plného sestavení
zůstává aktivní. Návod je v [anglickém dokumentu](AMD64-STACK-DIAGNOSTICS.md).
