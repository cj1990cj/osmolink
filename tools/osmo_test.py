"""
OsmoLink – PC-Testskript für DJI-Osmo-Kameras (Bluetooth LE).

Spielt eine GPS-Fernsteuerung nach, so wie in der offiziellen DJI-Demo
beschrieben (https://github.com/dji-sdk/Osmo-GPS-Controller-Demo).
Der Paketaufbau steckt in dji_protocol.py, hier ist nur Bluetooth und Menü.

Start:  python osmo_test.py      (Anleitung: tools/README.md)

Alle Pakete werden mit Zeitstempel in die Konsole und in eine Logdatei
im Ordner «mitschnitte» geschrieben. Dieser Ordner wird nicht auf GitHub
hochgeladen (er enthält Geräteadressen).
"""

import asyncio
import math
import random
import sys
from datetime import datetime, timezone
from pathlib import Path

import dji_protocol as dji

try:
    from bleak import BleakClient, BleakScanner
    from bleak.exc import BleakError
except ImportError:
    print("Die Bibliothek «bleak» fehlt.")
    print("Bitte zuerst installieren:  python -m pip install -r requirements.txt")
    sys.exit(1)

# ---------------------------------------------------------------------------
# Einstellungen
# ---------------------------------------------------------------------------

# Bluetooth-Adressen der Kamera (Q&A.md Zeile 9-12 der DJI-Demo)
UUID_NOTIFY = "0000fff4-0000-1000-8000-00805f9b34fb"   # Kamera -> PC
UUID_WRITE = "0000fff5-0000-1000-8000-00805f9b34fb"    # PC -> Kamera

# DJI im Werbe-Paket: Hersteller-Nummer 0x08AA, danach an Stelle 2 der Wert 0xFA.
# (Die DJI-Demo prüft Byte 0 = 0xAA, Byte 1 = 0x08, Byte 4 = 0xFA des rohen
#  Feldes; bleak trennt die ersten zwei Bytes als Hersteller-Nummer ab.)
DJI_HERSTELLER = 0x08AA
DJI_KENNBYTE = 0xFA

# Eigene Kennung, wie in der DJI-Demo (logic/key_logic.c Zeile 107-109).
# Die Kamera merkt sich damit vermutlich die Kopplung (Annahme).
EIGENE_GERAETE_ID = 0x12345678
EIGENE_MAC = bytes.fromhex("383456789ABC")

# Simulierte Fahrt für den GPS-Test
GPS_START_BREITE = 47.3769      # Grad Nord
GPS_START_LAENGE = 8.5417       # Grad Ost
GPS_HOEHE_M = 410.0
GPS_TEMPO_KMH = 15.0            # Richtung Norden
GPS_DAUER_S = 60

STUECK_GROESSE = 20             # Für den Garmin-Test: Pakete in 20-Byte-Stücken

# verify_mode der Verbindungsanfrage: 1 = erste Kopplung, Kamera zeigt immer den Code
# (protocol_data_segment.md). 0 = Kamera prüft selbst, ob sie uns kennt.
# Beide Werte funktionieren an der Osmo 360 II (0: Telemet am Handy, 1: dieses Skript).
# Wichtig: den Code an der Kamera innert ca. 20 s bestätigen, sonst lehnt sie ab.
PRUEF_MODUS = 1

LOG_ORDNER = Path(__file__).resolve().parent.parent / "mitschnitte"


# ---------------------------------------------------------------------------
# Protokollierung (Konsole + Datei)
# ---------------------------------------------------------------------------

class Protokoll:
    def __init__(self):
        LOG_ORDNER.mkdir(exist_ok=True)
        name = datetime.now().strftime("osmo_test_%Y%m%d_%H%M%S.log")
        self.pfad = LOG_ORDNER / name
        self._datei = open(self.pfad, "w", encoding="utf-8")

    def schreiben(self, text: str, konsole: bool = True):
        zeile = f"{datetime.now().strftime('%H:%M:%S.%f')[:-3]}  {text}"
        self._datei.write(zeile + "\n")
        self._datei.flush()
        if konsole:
            print(zeile)

    def schliessen(self):
        self._datei.close()


# ---------------------------------------------------------------------------
# Verbindung zur Kamera
# ---------------------------------------------------------------------------

class OsmoTester:
    def __init__(self, log: Protokoll):
        self.log = log
        self.client = None
        self.gefunden = []              # Ergebnis des letzten Scans
        self.angemeldet = False         # Handshake erfolgreich?
        self.stueck_modus = False       # Pakete in 20-Byte-Stücken senden?
        self._seq = 0
        self._sammler = dji.PaketSammler()
        self._wartende = {}             # SEQ -> Future für Antworten
        self._kamera_anfragen = asyncio.Queue()   # Verbindungsanfragen der Kamera
        self._letzter_status = None
        self.status = {}

    # ----- Hilfen -----

    def verbunden(self) -> bool:
        return self.client is not None and self.client.is_connected

    def _naechste_seq(self) -> int:
        self._seq = (self._seq + 1) & 0xFFFF
        return self._seq

    def _getrennt(self, _client):
        self.angemeldet = False
        self.log.schreiben("!! Verbindung zur Kamera wurde getrennt.")

    # ----- Empfang -----

    def _empfangen(self, _char, daten: bytearray):
        """Wird von bleak für jede Meldung der Kamera aufgerufen."""
        # Jede rohe Meldung in die Datei schreiben (auch solche, die nicht mit
        # 0xAA beginnen und darum ignoriert werden).
        self.log.schreiben(f"RX roh: {dji.hex_text(daten)}", konsole=False)
        for paket in self._sammler.fuettern(bytes(daten)):
            self._paket_verarbeiten(paket)

    def _paket_verarbeiten(self, paket: bytes):
        try:
            p = dji.paket_lesen(paket)
        except dji.PaketFehler as fehler:
            self.log.schreiben(f"RX FEHLER ({fehler}): {dji.hex_text(paket)}")
            return

        cmd = (p["cmd_set"], p["cmd_id"])
        art = "Antwort" if p["ist_antwort"] else "Befehl"
        kopf = f"RX {art} {p['cmd_set']:02X}{p['cmd_id']:02X} seq={p['seq']}"

        # Status-Meldungen kommen 2x pro Sekunde. In der Konsole nur zeigen,
        # wenn sich der Inhalt ändert – in der Datei steht jede Meldung.
        if cmd == dji.CMD_STATUS_PUSH and not p["ist_antwort"]:
            neu = p["nutzdaten"] != self._letzter_status
            self._letzter_status = p["nutzdaten"]
            self.status = dji.status_lesen(p["nutzdaten"])
            self.log.schreiben(f"{kopf}: {dji.hex_text(paket)}", konsole=neu)
            if neu:
                s = self.status
                self.log.schreiben(
                    f"   Status: {s.get('status_text')} | Modus 0x{s.get('modus', 0):02X}"
                    f" | Aufnahme {s.get('aufnahme_sekunden', '?')} s"
                    f" | Akku {s.get('akku_prozent', '?')} %")
            return

        self.log.schreiben(f"{kopf}: {dji.hex_text(paket)}")

        if cmd == dji.CMD_STATUS_NEU and not p["ist_antwort"]:
            n = p["nutzdaten"]
            if len(n) >= 2:
                name = n[2:2 + min(n[1], 21)].decode("ascii", "replace")
                self.log.schreiben(f"   Modus-Name der Kamera: {name}")
            return

        # Antwort auf einen unserer Befehle?
        if p["ist_antwort"]:
            wartend = self._wartende.pop(p["seq"], None)
            if wartend and not wartend.done():
                wartend.set_result(p)
            return

        # Verbindungsanfrage der Kamera (Schritt 3 im Handshake)
        if cmd == dji.CMD_VERBINDEN:
            self._kamera_anfragen.put_nowait(p)

    # ----- Senden -----

    async def _senden(self, cmd, cmd_typ, nutzdaten: bytes, seq=None, text=""):
        """Baut ein Paket und schreibt es zur Kamera. Gibt die SEQ-Nummer zurück."""
        if seq is None:
            seq = self._naechste_seq()
        paket = dji.paket_bauen(cmd[0], cmd[1], cmd_typ, nutzdaten, seq)
        # Wie die DJI-Demo: CmdType 0 (und Antwort-Pakete) ohne Bestätigung
        # schreiben, alles andere mit Bestätigung.
        mit_bestaetigung = (cmd_typ & 0x1F) != 0
        self.log.schreiben(f"TX {text} {cmd[0]:02X}{cmd[1]:02X} seq={seq}: {dji.hex_text(paket)}")
        if self.stueck_modus:
            for i in range(0, len(paket), STUECK_GROESSE):
                await self.client.write_gatt_char(
                    UUID_WRITE, paket[i:i + STUECK_GROESSE], response=mit_bestaetigung)
        else:
            await self.client.write_gatt_char(UUID_WRITE, paket, response=mit_bestaetigung)
        return seq

    async def _befehl(self, cmd, cmd_typ, nutzdaten: bytes, text: str, warten_s: float = 5.0):
        """Sendet einen Befehl und wartet auf die Antwort. Gibt None bei Zeitüberschreitung."""
        seq = self._naechste_seq()
        wartend = asyncio.get_running_loop().create_future()
        self._wartende[seq] = wartend
        await self._senden(cmd, cmd_typ, nutzdaten, seq=seq, text=text)
        try:
            return await asyncio.wait_for(wartend, warten_s)
        except asyncio.TimeoutError:
            self._wartende.pop(seq, None)
            return None

    # ----- Menü 1: Scannen -----

    async def scannen(self):
        print("\nSuche 8 Sekunden nach Kameras ... (Kamera muss eingeschaltet sein)")
        geraete = await BleakScanner.discover(timeout=8.0, return_adv=True)
        self.gefunden = []
        for geraet, werbung in geraete.values():
            name = werbung.local_name or geraet.name or ""
            hersteller = werbung.manufacturer_data.get(DJI_HERSTELLER)
            sicher = hersteller is not None and len(hersteller) >= 3 and hersteller[2] == DJI_KENNBYTE
            vielleicht = hersteller is not None or any(w in name.lower() for w in ("osmo", "dji"))
            if not (sicher or vielleicht):
                continue
            self.gefunden.append((geraet, werbung, sicher))
            roh = ", ".join(f"0x{k:04X}: {dji.hex_text(v)}" for k, v in werbung.manufacturer_data.items())
            self.log.schreiben(
                f"SCAN {name or '(ohne Name)'} | {geraet.address} | {werbung.rssi} dBm | "
                f"Hersteller-Daten: {roh or '-'}", konsole=False)

        self.gefunden.sort(key=lambda e: e[1].rssi, reverse=True)
        if not self.gefunden:
            print("Keine DJI-Kamera gefunden.")
            print("Tipps: Kamera einschalten, nahe an den PC legen, Bluetooth am PC einschalten,")
            print("       an der Kamera unter Einstellungen > Drahtlose Verbindung prüfen.")
            print("       Mimo-App am Handy schliessen (sie besetzt sonst die Kamera).")
            return
        print(f"\n{len(self.gefunden)} Gerät(e) gefunden:")
        for nr, (geraet, werbung, sicher) in enumerate(self.gefunden, 1):
            name = werbung.local_name or geraet.name or "(ohne Name)"
            hinweis = "DJI-Kamera laut DJI-Kennung" if sicher else "unsicher: Kennung weicht von der DJI-Doku ab"
            print(f"  {nr}. {name:<24} {geraet.address}   {werbung.rssi} dBm   [{hinweis}]")

    # ----- Menü 2: Verbinden + Handshake -----

    async def verbinden(self):
        if self.verbunden():
            print("Schon verbunden. Zuerst trennen (Menü 6).")
            return
        if not self.gefunden:
            await self.scannen()
            if not self.gefunden:
                return
        nr = 1
        if len(self.gefunden) > 1:
            eingabe = await fragen(f"Welche Kamera? Nummer 1-{len(self.gefunden)}: ")
            if not eingabe.isdigit() or not 1 <= int(eingabe) <= len(self.gefunden):
                print("Ungültige Nummer.")
                return
            nr = int(eingabe)
        geraet, werbung, _ = self.gefunden[nr - 1]

        self.log.schreiben(f"Verbinde mit {werbung.local_name or geraet.name} ({geraet.address}) ...")
        self._sammler = dji.PaketSammler()
        self._wartende.clear()
        self._kamera_anfragen = asyncio.Queue()
        self._letzter_status = None
        self.angemeldet = False
        self.client = BleakClient(geraet, disconnected_callback=self._getrennt)
        await self.client.connect()
        self.log.schreiben(f"Bluetooth verbunden. Paketgrösse (MTU): {self.client.mtu_size} Bytes")

        # Prüfen, ob die Kamera die erwarteten Characteristics hat
        vorhanden = {c.uuid.lower() for s in self.client.services for c in s.characteristics}
        if UUID_NOTIFY not in vorhanden or UUID_WRITE not in vorhanden:
            self.log.schreiben("FEHLER: Die Kamera hat die Characteristics FFF4/FFF5 nicht.")
            self.log.schreiben("Gefundene Services und Characteristics (bitte an Claude weitergeben):")
            for s in self.client.services:
                self.log.schreiben(f"   Service {s.uuid}")
                for c in s.characteristics:
                    self.log.schreiben(f"      {c.uuid}  {','.join(c.properties)}")
            await self.trennen()
            return

        await self.client.start_notify(UUID_NOTIFY, self._empfangen)
        self.log.schreiben("Meldungen der Kamera eingeschaltet (FFF4). Warte 2 Sekunden ...")
        await asyncio.sleep(2.0)    # wie die DJI-Demo (connect_logic.c Zeile 219)

        if await self._handshake():
            self.angemeldet = True
            await self._nach_anmeldung()

    async def _handshake(self) -> bool:
        """Anmeldung nach DJI-Doku (protocol_data_segment.md Zeile 45-64)."""
        code = random.randint(0, 9999)
        print()
        print("  >>> Schau jetzt auf die Kamera. <<<")
        print(f"  >>> Zeigt sie ein Fenster mit einem Code, muss er {code:04d} sein. Bitte bestätigen. <<<")
        print()

        # Schritt 1: unsere Anfrage. verify_mode 0 = Kamera entscheidet selbst,
        # ob sie nachfragt (so macht es die DJI-Demo, key_logic.c Zeile 111).
        anfrage = dji.nutzdaten_verbinden(EIGENE_GERAETE_ID, EIGENE_MAC, pruef_modus=PRUEF_MODUS, pruef_code=code)
        antwort = await self._befehl(dji.CMD_VERBINDEN, dji.CMD_ANTWORT_PFLICHT, anfrage,
                                     "Verbindungsanfrage", warten_s=1.0)

        # Schritt 2: sofortige Antwort der Kamera
        if antwort is not None:
            n = antwort["nutzdaten"]
            rueckgabe = n[4] if len(n) >= 5 else None
            if rueckgabe != 0:
                self.log.schreiben(
                    f"FEHLER: Kamera lehnt die Anfrage ab ({dji.RUECKGABE.get(rueckgabe, rueckgabe)}).")
                await self.trennen()
                return False
            self.log.schreiben("Kamera hat die Anfrage angenommen. Warte auf Bestätigung (max. 30 s) ...")
        else:
            self.log.schreiben("Keine direkte Antwort der Kamera. Warte trotzdem auf ihre Anfrage (max. 30 s) ...")

        # Schritt 3: Anfrage der Kamera mit dem Ergebnis
        try:
            p = await asyncio.wait_for(self._kamera_anfragen.get(), 30.0)
        except asyncio.TimeoutError:
            self.log.schreiben("FEHLER: Die Kamera hat sich nicht gemeldet (30 s abgelaufen).")
            self.log.schreiben("Mögliche Gründe: Fenster an der Kamera nicht bestätigt, die Kamera versteht")
            self.log.schreiben("dieses Protokoll nicht, oder die Mimo-App ist noch mit der Kamera verbunden.")
            await self.trennen()
            return False

        try:
            k = dji.verbinden_lesen(p["nutzdaten"])
        except dji.PaketFehler as fehler:
            self.log.schreiben(f"FEHLER: Anfrage der Kamera nicht lesbar ({fehler}).")
            await self.trennen()
            return False

        # Kamera-Modell anzeigen. Die Kennung kann in der oberen oder unteren
        # Hälfte der Zahl stehen (Annahme, die Doku legt das nicht fest).
        gid = k["geraete_id"]
        modell = dji.KAMERA_MODELLE.get(gid & 0xFFFF) or dji.KAMERA_MODELLE.get(gid >> 16)
        self.log.schreiben(
            f"Kamera meldet device_id 0x{gid:08X} -> "
            f"{modell or 'UNBEKANNT (nicht in der DJI-Liste, bitte notieren!)'}")

        if k["pruef_modus"] != 2:
            self.log.schreiben(f"FEHLER: Unerwarteter verify_mode {k['pruef_modus']} (erwartet 2).")
            await self.trennen()
            return False
        if k["pruef_code"] != 0:
            self.log.schreiben("FEHLER: Die Kamera hat die Verbindung abgelehnt.")
            await self.trennen()
            return False

        # Schritt 4: unsere Antwort mit derselben SEQ-Nummer
        await self._senden(dji.CMD_VERBINDEN, dji.ACK_OHNE_ANTWORT,
                           dji.nutzdaten_verbinden_antwort(EIGENE_GERAETE_ID),
                           seq=p["seq"], text="Verbindungs-Antwort")
        self.log.schreiben("=== Anmeldung erfolgreich. Die Kamera ist bereit. ===")
        return True

    async def _nach_anmeldung(self):
        """Version abfragen und Status abonnieren (wie die DJI-Demo, key_logic.c Zeile 132-142)."""
        antwort = await self._befehl(dji.CMD_VERSION, dji.CMD_ANTWORT_PFLICHT, b"", "Version abfragen")
        if antwort is not None and len(antwort["nutzdaten"]) > 2:
            text = "".join(chr(b) if 32 <= b < 127 else " " for b in antwort["nutzdaten"][2:])
            self.log.schreiben(f"   Kamera-Version: {' '.join(text.split())}")
        else:
            self.log.schreiben("   Keine Antwort auf die Versions-Abfrage (nicht schlimm).")
        await self._senden(dji.CMD_STATUS_ABO, dji.CMD_OHNE_ANTWORT,
                           dji.nutzdaten_status_abo(), text="Status abonnieren")

    # ----- Menü 3/4/7: Aufnahme -----

    def _bereit(self) -> bool:
        if not self.verbunden():
            print("Nicht verbunden. Zuerst Menü 2 wählen.")
            return False
        if not self.angemeldet:
            print("Bluetooth ist verbunden, aber die Anmeldung hat nicht geklappt. Bitte Menü 6, dann Menü 2.")
            return False
        return True

    async def aufnahme(self, start: bool):
        if not self._bereit():
            return
        text = "Aufnahme starten" if start else "Aufnahme stoppen"
        antwort = await self._befehl(dji.CMD_AUFNAHME, dji.CMD_ANTWORT_MOEGLICH,
                                     dji.nutzdaten_aufnahme(start), text)
        self._antwort_zeigen(antwort, text)

    async def aufnahmetaste(self):
        if not self._bereit():
            return
        antwort = await self._befehl(dji.CMD_TASTE, dji.CMD_ANTWORT_MOEGLICH,
                                     dji.nutzdaten_taste(0x01), "Aufnahmetaste")
        self._antwort_zeigen(antwort, "Aufnahmetaste")

    def _antwort_zeigen(self, antwort, text: str):
        if antwort is None:
            self.log.schreiben(f"   {text}: keine Antwort der Kamera innert 5 s. Bitte an der Kamera nachsehen.")
            return
        n = antwort["nutzdaten"]
        rueckgabe = n[0] if n else None
        self.log.schreiben(f"   {text}: Kamera antwortet «{dji.RUECKGABE.get(rueckgabe, rueckgabe)}»")

    # ----- Menü 5: GPS-Test -----

    async def gps_test(self):
        if not self._bereit():
            return
        tempo_ms = GPS_TEMPO_KMH / 3.6
        # 1 Grad Breite sind rund 111 320 m
        grad_pro_sekunde = tempo_ms / 111320.0
        print(f"\nSende {GPS_DAUER_S} Sekunden lang jede Sekunde ein GPS-Paket "
              f"({GPS_TEMPO_KMH:.0f} km/h Richtung Norden).")
        print("Hinweis: Für ein Ergebnis in Mimo muss die Kamera währenddessen aufnehmen.\n")
        schleife = asyncio.get_running_loop()
        start = schleife.time()
        for i in range(GPS_DAUER_S):
            if not self.verbunden():
                print("GPS-Test abgebrochen: Verbindung verloren.")
                return
            jetzt = datetime.now(timezone.utc)
            breite = GPS_START_BREITE + i * grad_pro_sekunde
            nutzdaten = dji.nutzdaten_gps(
                jetzt.year, jetzt.month, jetzt.day, jetzt.hour, jetzt.minute, jetzt.second,
                breite, GPS_START_LAENGE, GPS_HOEHE_M,
                tempo_nord_ms=tempo_ms * math.cos(0.0),    # Kurs 0 Grad = Norden
                tempo_ost_ms=tempo_ms * math.sin(0.0),
                tempo_abwaerts_ms=0.0)
            await self._senden(dji.CMD_GPS, dji.CMD_OHNE_ANTWORT, nutzdaten,
                               text=f"GPS {i + 1}/{GPS_DAUER_S} ({breite:.6f} N)")
            # Genau im Sekundentakt bleiben
            await asyncio.sleep(max(0.0, start + (i + 1) - schleife.time()))
        print("GPS-Test fertig.")

    # ----- Menü 6: Trennen -----

    async def trennen(self):
        if self.client is None:
            print("Nicht verbunden.")
            return
        try:
            if self.client.is_connected:
                await self.client.disconnect()
        except (BleakError, OSError) as fehler:
            self.log.schreiben(f"Hinweis beim Trennen: {fehler}")
        self.client = None
        self.angemeldet = False
        self.log.schreiben("Getrennt.")


# ---------------------------------------------------------------------------
# Menü
# ---------------------------------------------------------------------------

async def fragen(text: str) -> str:
    """Liest eine Eingabe, ohne den Bluetooth-Empfang zu blockieren."""
    return (await asyncio.to_thread(input, text)).strip()


def menue_zeigen(t: OsmoTester):
    if t.verbunden() and t.angemeldet:
        zustand = "verbunden und angemeldet"
        if t.status:
            zustand += f" | Kamera: {t.status.get('status_text')}"
    elif t.verbunden():
        zustand = "Bluetooth verbunden, NICHT angemeldet"
    else:
        zustand = "nicht verbunden"
    print()
    print("=" * 62)
    print(f" OsmoLink Testskript   [{zustand}]")
    print("=" * 62)
    print(" 1  Scannen (DJI-Kameras in der Nähe anzeigen)")
    print(" 2  Verbinden + Anmeldung")
    print(" 3  Aufnahme starten")
    print(" 4  Aufnahme stoppen")
    print(" 5  GPS-Test (60 Sekunden, 1 Paket pro Sekunde)")
    print(" 6  Trennen")
    print(" 7  Aufnahmetaste drücken (anderer Weg für Start/Stopp)")
    print(f" 8  Garmin-Test: Pakete in 20-Byte-Stücken senden  [{'EIN' if t.stueck_modus else 'aus'}]")
    print(" 0  Beenden")


async def hauptprogramm():
    log = Protokoll()
    tester = OsmoTester(log)
    print(f"Logdatei: {log.pfad}")
    try:
        while True:
            menue_zeigen(tester)
            wahl = await fragen("Auswahl: ")
            try:
                if wahl == "1":
                    await tester.scannen()
                elif wahl == "2":
                    await tester.verbinden()
                elif wahl == "3":
                    await tester.aufnahme(True)
                elif wahl == "4":
                    await tester.aufnahme(False)
                elif wahl == "5":
                    await tester.gps_test()
                elif wahl == "6":
                    await tester.trennen()
                elif wahl == "7":
                    await tester.aufnahmetaste()
                elif wahl == "8":
                    tester.stueck_modus = not tester.stueck_modus
                    log.schreiben(f"20-Byte-Stücke: {'EIN' if tester.stueck_modus else 'aus'}")
                elif wahl == "0":
                    break
                else:
                    print("Bitte eine Zahl aus dem Menü eingeben.")
            except asyncio.TimeoutError:
                log.schreiben("FEHLER: Zeitüberschreitung. Ist die Kamera eingeschaltet und in der Nähe?")
            except BleakError as fehler:
                log.schreiben(f"FEHLER (Bluetooth): {fehler}")
                print("Tipps: Ist Bluetooth am PC eingeschaltet? Ist die Kamera an und in der Nähe?")
                print("       Ist die Mimo-App am Handy geschlossen?")
            except OSError as fehler:
                log.schreiben(f"FEHLER (Windows-Bluetooth): {fehler}")
                print("Tipp: Bluetooth am PC aus- und wieder einschalten, dann nochmals versuchen.")
            # Kurz warten, damit Meldungen der Kamera vor dem Menü erscheinen
            await asyncio.sleep(0.3)
    finally:
        if tester.client is not None:
            await tester.trennen()
        log.schliessen()
        print(f"Beendet. Logdatei: {log.pfad}")


if __name__ == "__main__":
    try:
        asyncio.run(hauptprogramm())
    except (KeyboardInterrupt, EOFError):
        print("\nAbgebrochen.")
