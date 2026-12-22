# M12c: řízené obnovení diskového ovladače

[English](STORAGE-RECOVERY-M12C.md) | **Čeština**

Experimentální ruční test QEMU, nikoli povinná produkční brána. Ověřuje řízené obnovení AHCI přes RS při bootu z existujícího UEFI USB obrazu do RAM-rootu. Zatím neověřuje samovolnou obnovu po chybě nebo pádu ovladače, IDE ani fyzický hardware. Úspěch lze potvrdit až skutečným guest testem.

Ruční workflow `MINIX M12c controlled AHCI refresh` vyžaduje úspěšný MINIX E2E běh a přesnou revizi zdrojového obrazu, kontroluje dekomprimovaný USB obraz a zaznamená revizi testovacího skriptu zvlášť. Při chybějícím či expirovaném artefaktu selže, nepoužije jiný obraz nebo řadič. Lokální spuštění s ověřeným obrazem a kopiemi OVMF:

```sh
python3 releasetools/test_qa_ahci_refresh.py
cp /usr/share/OVMF/OVMF_CODE.fd ./m12c-code.fd
cp /usr/share/OVMF/OVMF_VARS.fd ./m12c-vars.fd
MINIX_TEST_HEADLESS=1 python3 releasetools/test_minix_uefi.py --ahci-recovery \
    minix_x86_usb.img ./m12c-code.fd ./m12c-vars.fd ./m12c-logs
```

## Bezpečnost a podmínky úspěchu

- Skript sám vytvoří nový privátní 16MiB běžný soubor jako disk. Nelze dodat vlastní disk nebo zařízení hostitele. USB je jen pro čtení, žádný instalovaný disk, optický disk ani náhradní root není připojen.
- Před zápisem nebo obnovením ovladače ověří `sysenv bootramdisk=1`, `sysenv ahci=yes`, jediný MFS root `bootramdisk`, absenci připojených zařízení cXdY, kapacitu a unikátní značku zapsanou hostitelem do prvního sektoru.
- Zapíše/vyčte druhý zarovnaný sektor, synchronizuje, znovu ověří root i značku a spustí `minix-service refresh ahci_0`. Původní ramdisk rc startuje AHCI pod tímto labelem s `-c`; RS `do_refresh` odpovídá až po dokončení.
- Po obnovení ověří nezměněný RAM-root, značku a předchozí data, pak zapíše/vyčte třetí sektor. Po ukončení QEMU porovná celý scratch obraz s očekávanými bajty a kontrolní součet USB. Timeout, změněné či chybějící údaje znamenají chybu.
- Nepoužívá `kill -KILL` na systémovou službu ani `minix-service fi`; v tomto prostředí by nedokazovaly automatickou obnovu diskového ovladače.

Další etapy: vytvořit samostatný IDE RAM-root profil (současný EFI USB zavaděč nastavuje `ahci=yes`), ověřit `at_wini_0` nezávisle na rootu, v QEMU injektovat kontrolovanou I/O chybu na dočasném disku a ověřit omezené šíření chyby a automatickou obnovu přes RS i za SMP. Obnova ovladače připojeného systémového rootu potřebuje samostatný návrh.
