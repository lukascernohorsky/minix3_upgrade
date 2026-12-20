# M11 – Obnova služby po neočekávaném ukončení

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Stav první implementace je popsán níže.

## První implementace

Samostatná služba `rsprobe` po čerstvém startu zavolá sef_exit(1) až po návratu ze sef_startup. Po SEF_INIT_RESTART čeká na zprávy. Nepřidává příkaz pro pád ani se neinstaluje do produkčního obrazu.

Lokální test spustíte z kořene repozitáře příkazem `python3 releasetools/rs_probe/test_probe.py`.

Hostitelská náhrada SEF a kontrola pořadí značek prošly. Pro nativní ověření sestavit `releasetools/rs_probe` pomocí nbmake-i386 v připraveném stromu. Do jednorázového hosta zkopírovat rsprobe a rsprobe.conf do /tmp. Na samostatné sériové konzoli spustit `echo RS_PROBE_BEGIN` a `minix-service up /tmp/rsprobe -config /tmp/rsprobe.conf`. Po hlášení restarted ověřit odezvu systému a spustit `minix-service down rsprobe && echo RS_PROBE_DOWN_OK`. Při chybě zahodit snapshot. Na hostiteli spustit `python3 releasetools/rs_probe/check.py serial.log`. RS může zachovat endpoint. Značky samy nedokládají obnovu klientského IPC, grantů ani chování při opakovaných pádech.

## Výchozí stav

`releasetools/test_minix_uefi.py` v testu `service-refresh` obnovuje random přes minix-service a ověřuje čtení z urandom. `minix/servers/rs/manager.c` již pracuje s restart_service a omezeným odkladem restartů. Chování po pádu vyžaduje samostatný test.

## Postup po samostatně kontrolovatelných změnách

1. Přidat pomocnou službu pouze do testovacího obrazu. Poskytne jednoduchý dotaz na generaci instance a příkaz k jednorázovému ukončení dostupný jen testovacímu klientovi. Nepřidávat rozhraní k vyvolání pádu do produkčních služeb.
2. Zaznamenat label, endpoint a generaci. Přerušit testovací službu během rozpracovaného požadavku. Klient musí obdržet řízenou chybu nebo výsledek podle kontraktu a po novém vyhledání služby navázat spojení.
3. Ověřit, že starý endpoint nemůže dokončit nový požadavek a původní granty klient odvolal. Opakovat jen bezpečně opakovatelné operace. Částečně provedený zápis nesmí být automaticky zopakován.
4. Porovnat chování `manager.c` a `request.c` s nastavením služby, zvlášť pro SF_USE_COPY. Změny plánování restartů oddělit od testu a provést jen při prokázané odchylce.

## Akceptační testy

- [ ] Porovnat řízený refresh, jednorázový pád a opakované ukončení. Měřit dobu do první úspěšné odpovědi nové instance a počet pokusů. Ověřit odklad podle politiky RS.
- [ ] Při opakovaných pádech ověřit, že konzole a nezávislá služba nadále odpovídají. Selhání přihlášení nebo reset stroje označit jako chybu.
- [ ] Po testu službu zastavit, ověřit uvolnění prostředků a nepřítomnost testovacího rozhraní v běžném obrazu. Ověřit také odmítnutí požadavku od neoprávněného klienta.

## Závislosti a postup při regresi

První fáze běží pouze v izolovaném QEMU. Vynechat VM, VFS a ovladač kořenového disku. Obnovu služby s aktivním DMA řešit až po ověření zastavení řadiče v M08b nebo M12.

## Doklady pro přijetí

Do implementačního PR přiložit revizi a konfiguraci sestavení, příkazy, výsledky jednotlivých testů a odkaz na diagnostiku bez soukromých údajů. Rozlišit simulaci, QEMU a fyzický stroj. Přeskočený povinný test označit jako neověřený. Pro zápisové testy používat výhradně dočasné obrazy.

## English summary

Exercise unexpected termination of a disposable test service. Check endpoint replacement, client recovery and restart throttling separately from controlled refresh. The SEF stub and transcript checks passed. This standalone test service exits after fresh initialization only. Real RS restart, grant cleanup and client reconnection remain unverified.

## Obnova random po [CI #79](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50621027575)

První čtení 32 bajtů a refresh uspěly. Druhé čtení vrátilo EAGAIN. Ovladač může tuto chybu vracet, dokud znovu nezíská dostatek entropie. Jeho pravidla se nemění.

Sonda service-refresh vyžaduje jeden celý 32bajtový blok před restartem i po něm. Pouze po úspěšném restartu opakuje čtení při hlášení EAGAIN v locale C, nejvýše po 30 sekundových prodlevách. Chyba restartu, jiné chyby čtení a krátký blok test ukončí neúspěchem. Výstup dd zůstává v sériovém protokolu bez obsahu náhodných dat.

Hostitelský test `python3 releasetools/test_qa_minix_runtime.py` spouští skutečný příkaz sondy se simulovanými zařízeními. Prošlo všech šest variant včetně přechodné a trvalé nedostupnosti. V rozšířeném CI zbývá ověřit obnovení služby a následnou odezvu shellu.
