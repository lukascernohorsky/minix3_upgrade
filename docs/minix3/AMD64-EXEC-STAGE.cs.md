# Příprava nativního statického exec pro AMD64

[English](AMD64-EXEC-STAGE.md)

Kandidát fork zachovává samostatně zkopírovanou počáteční rezervu haldy
a omezuje přenosy signálů a vstupu exec na právě doručený požadavek.
VFS zachovává kontrolu cesty a práva spuštění, poté umožní VM přečíst
přesný statický ELF soubor a zkopírovaný zásobník volajícího pomocí
přímých grantů pouze pro čtení. VM kontroluje ELF64, argv/envp,
ps_strings, statickou pomocnou oblast a hranice paměti před alokací
zcela samostatného obrazu. Kód je RX, data R/NX nebo RW/NX.
Neúplné čtení, neplatný zásobník a selhání alokace se vracejí jako chyby.

Samostatný test požaduje skutečný požadavek potomka, předání VFS, VM a
návrat ENOTSUP se zachovaným původním adresním prostorem. VM připravené
stránky uvolní; nejde o úspěšný execve. Následuje atomická výměna
adresního prostoru, zachování identity a platných oprávnění procesu,
uzavření příslušných deskriptorů přes VFS, dokončení transakce PM a
skutečný start shellu. Set-ID a dynamické spouštění nejsou ověřeny.

Další kandidát přidává interní výměnu neaktivního adresního prostoru.
Před zveřejněním metadat kontroluje identitu původního prostoru a úplný
seznam samostatného nového prostoru; registry a blokování procesu
zůstávají zachovány. Hostitelský test ověřuje zachování starého prostoru
při chybě i nové nezávislé stránky při úspěchu. Tento test nepřepíná
aktivní proces. VFS pro vlastní připnuté buffery používá u stat/read
běžné přímé granty; pravidla pro cizí buffery zůstávají zachována.
