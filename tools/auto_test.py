"""
OsmoLink – automatischer Testablauf (ohne Menü).

Ablauf:
  Durchgang A: normal (ganze Pakete)   – Verbinden, Aufnahme, 60 s GPS, Stopp, Trennen
  Durchgang B: Garmin-Test (20 Bytes)  – dasselbe, alle Pakete in 20-Byte-Stücken
Danach in Mimo die beiden neuesten Videos prüfen (Dashboard / Karte).

Start: Doppelklick auf auto_test_starten.bat
"""

import asyncio

import osmo_test as ot


async def fragen_auto(text: str) -> str:
    # Bei mehreren Kameras automatisch die mit dem stärksten Signal (Nr. 1)
    print(text + "1  (automatisch gewählt)")
    return "1"


ot.fragen = fragen_auto


async def durchgang(tester: ot.OsmoTester, log: ot.Protokoll, name: str, stuecke: bool) -> bool:
    log.schreiben("")
    log.schreiben(f"################ Durchgang {name} ({'20-Byte-Stücke' if stuecke else 'ganze Pakete'}) ################")
    tester.stueck_modus = stuecke
    await tester.scannen()
    if not tester.gefunden:
        log.schreiben(f"Durchgang {name}: keine Kamera gefunden – abgebrochen.")
        return False
    await tester.verbinden()
    if not (tester.verbunden() and tester.angemeldet):
        log.schreiben(f"Durchgang {name}: Anmeldung fehlgeschlagen – abgebrochen.")
        await tester.trennen()
        return False
    await asyncio.sleep(2.0)
    await tester.aufnahme(True)
    await asyncio.sleep(2.0)
    await tester.gps_test()
    await asyncio.sleep(1.0)
    await tester.aufnahme(False)
    await asyncio.sleep(3.0)
    await tester.trennen()
    log.schreiben(f"Durchgang {name}: fertig.")
    return True


async def main():
    log = ot.Protokoll()
    print(f"Logdatei: {log.pfad}")
    ergebnisse = {}
    try:
        for name, stuecke in (("A", False), ("B", True)):
            tester = ot.OsmoTester(log)
            try:
                ergebnisse[name] = await durchgang(tester, log, name, stuecke)
            except Exception as fehler:  # noqa: BLE001 – alles protokollieren, weitermachen
                log.schreiben(f"Durchgang {name}: FEHLER {type(fehler).__name__}: {fehler}")
                ergebnisse[name] = False
                if tester.client is not None:
                    await tester.trennen()
            await asyncio.sleep(5.0)
    finally:
        log.schreiben("")
        log.schreiben("=========== ZUSAMMENFASSUNG ===========")
        for name, ok in ergebnisse.items():
            log.schreiben(f"Durchgang {name}: {'durchgelaufen' if ok else 'NICHT durchgelaufen'}")
        log.schreiben("Jetzt in Mimo die neuesten Videos öffnen: Dashboard und Karte vorhanden?")
        log.schliessen()


if __name__ == "__main__":
    asyncio.run(main())
