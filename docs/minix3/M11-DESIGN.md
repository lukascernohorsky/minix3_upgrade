# M11 – Obnova služby po neočekávaném ukončení

**Návrh implementace k revizi.** Výchozí stav [build-e2e @ 0f55511](https://github.com/lukascernohorsky/minix3_upgrade/tree/0f55511ba9b5c00e78c83fd809a87977c02f8fac). Popisované změny a kritéria čekají na implementaci a ověření.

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

Exercise unexpected termination of a disposable test service. Check endpoint replacement, client recovery and restart throttling separately from controlled refresh. This proposal changes documentation only. The acceptance checklist above is pending.
