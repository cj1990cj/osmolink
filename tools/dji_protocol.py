"""
DJI R SDK Protokoll – Paketaufbau und Prüfsummen.

Diese Datei enthält NUR reine Rechenlogik (kein Bluetooth), damit sie später
1:1 nach Monkey C (Garmin) übertragen werden kann.

Quelle für alles hier: offizielle DJI-Demo
  https://github.com/dji-sdk/Osmo-GPS-Controller-Demo
  - docs/protocol.md               (Paketaufbau)
  - docs/protocol_data_segment.md  (Befehle und Felder)
  - utils/crc/custom_crc16.*, custom_crc32.*  (Prüfsummen)

Alle Zahlen im Paket sind «little-endian» (kleinstes Byte zuerst).
"""

import struct

# ---------------------------------------------------------------------------
# Konstanten
# ---------------------------------------------------------------------------

SOF = 0xAA               # Start-Byte jedes Pakets (protocol.md Zeile 15)
KOPF_LAENGE = 12         # SOF bis CRC-16 (ohne CmdSet/CmdID)
MIN_LAENGE = 16          # Kopf (12) + CRC-32 (4), ohne Daten

# CmdType (README.md Zeile 123-131 der DJI-Demo)
CMD_OHNE_ANTWORT = 0x00      # Befehl, keine Antwort nötig
CMD_ANTWORT_MOEGLICH = 0x01  # Befehl, Antwort erwünscht, aber kein Fehler ohne
CMD_ANTWORT_PFLICHT = 0x02   # Befehl, Antwort zwingend
ACK_OHNE_ANTWORT = 0x20      # Antwort-Paket (Bit 5 gesetzt)

# Befehle (CmdSet, CmdID) – protocol_data_segment.md
CMD_VERSION = (0x00, 0x00)        # Version abfragen
CMD_TASTE = (0x00, 0x11)          # Tastendruck melden
CMD_GPS = (0x00, 0x17)            # GPS-Daten senden
CMD_VERBINDEN = (0x00, 0x19)      # Verbindungsanfrage (Handshake)
CMD_STATUS_PUSH = (0x1D, 0x02)    # Kamera meldet Status
CMD_AUFNAHME = (0x1D, 0x03)       # Aufnahme starten/stoppen
CMD_STATUS_ABO = (0x1D, 0x05)     # Status abonnieren
CMD_STATUS_NEU = (0x1D, 0x06)     # Kamera meldet Modus-Name (neue Kameras)

# Gerätekennungen der Kameras (protocol_data_segment.md Zeile 7-13).
# Die Osmo 360 II steht NICHT in der DJI-Liste.
# ACHTUNG (Test 19.12.2026): Die Osmo 360 II meldet beim Handshake
# device_id 0x0000FF33, also dieselbe Kennung wie die Osmo Action 4.
# Die Kennung allein sagt darum nicht sicher, welches Modell es ist.
# Zuverlässiger ist die Versions-Abfrage (0x0000): «OSMO360II ...».
KAMERA_MODELLE = {
    0xFF33: "Osmo Action 4 (auch Osmo 360 II meldet 0xFF33)",
    0xFF44: "Osmo Action 5 Pro",
    0xFF55: "Osmo Action 6",
    0xFF66: "Osmo 360",
}

# Rückgabewerte (protocol_data_segment.md Zeile 17-22)
RUECKGABE = {
    0x00: "OK",
    0x01: "Befehl nicht verstanden",
    0x02: "Befehl fehlgeschlagen",
    0xFF: "Unbekannter Fehler",
}

# Kamerastatus (protocol_data_segment.md Zeile 221)
KAMERA_STATUS = {
    0x00: "Bildschirm aus",
    0x01: "Bereit (Live-Bild, keine Aufnahme)",
    0x02: "Wiedergabe",
    0x03: "Foto oder Aufnahme läuft",
    0x05: "Vor-Aufnahme",
}


# ---------------------------------------------------------------------------
# Prüfsummen
# ---------------------------------------------------------------------------
# Die DJI-Demo nutzt Tabellen (custom_crc16.c / custom_crc32.c). Die Tabellen
# entsprechen den Standard-Verfahren CRC-16 (Polynom 0xA001) und CRC-32
# (Polynom 0xEDB88320), aber mit dem besonderen Startwert 0x3AA3 und ohne
# Schluss-Umkehrung (custom_crc16.h Zeile 52 und 73, custom_crc32.h Zeile 52
# und 73). Hier wird Bit für Bit gerechnet – das braucht keine Tabelle und
# spart später Speicher auf der Uhr. Die Unit-Tests prüfen das Ergebnis
# gegen echte Pakete aus der DJI-Demo.

CRC_STARTWERT = 0x3AA3


def crc16(daten: bytes) -> int:
    """CRC-16 über den Paketkopf (SOF bis SEQ, also 10 Bytes)."""
    crc = CRC_STARTWERT
    for byte in daten:
        crc ^= byte
        for _ in range(8):
            if crc & 1:
                crc = (crc >> 1) ^ 0xA001
            else:
                crc >>= 1
    return crc & 0xFFFF


def crc32(daten: bytes) -> int:
    """CRC-32 über das ganze Paket ohne die letzten 4 Bytes."""
    crc = CRC_STARTWERT
    for byte in daten:
        crc ^= byte
        for _ in range(8):
            if crc & 1:
                crc = (crc >> 1) ^ 0xEDB88320
            else:
                crc >>= 1
    return crc & 0xFFFFFFFF


# ---------------------------------------------------------------------------
# Paket bauen und lesen
# ---------------------------------------------------------------------------

def paket_bauen(cmd_set: int, cmd_id: int, cmd_typ: int, nutzdaten: bytes, seq: int) -> bytes:
    """
    Baut ein vollständiges Paket (protocol.md Zeile 13-23,
    dji_protocol_parser.c Funktion protocol_create_frame).

    Aufbau:
      0      SOF = 0xAA
      1-2    Version (Bits 15-10, immer 0) + Gesamtlänge (Bits 9-0)
      3      CmdType
      4      ENC = 0 (keine Verschlüsselung)
      5-7    reserviert = 0
      8-9    SEQ (Laufnummer)
      10-11  CRC-16 über Bytes 0-9
      12     CmdSet
      13     CmdID
      14..   Nutzdaten
      Ende   CRC-32 über alles davor (4 Bytes)
    """
    laenge = KOPF_LAENGE + 2 + len(nutzdaten) + 4
    if laenge > 0x03FF:
        raise ValueError("Paket zu lang (maximal 1023 Bytes)")
    kopf = struct.pack("<BHBB3sH", SOF, laenge & 0x03FF, cmd_typ, 0x00, b"\x00\x00\x00", seq & 0xFFFF)
    kopf += struct.pack("<H", crc16(kopf))
    rumpf = kopf + bytes([cmd_set, cmd_id]) + nutzdaten
    return rumpf + struct.pack("<I", crc32(rumpf))


class PaketFehler(Exception):
    """Ein empfangenes Paket ist ungültig."""


def paket_lesen(paket: bytes) -> dict:
    """
    Prüft und zerlegt ein Paket (dji_protocol_parser.c Funktion
    protocol_parse_notification). Wirft PaketFehler bei Problemen.
    """
    if len(paket) < MIN_LAENGE:
        raise PaketFehler("Paket zu kurz")
    if paket[0] != SOF:
        raise PaketFehler(f"Falsches Start-Byte 0x{paket[0]:02X} (erwartet 0xAA)")
    ver_laenge = paket[1] | (paket[2] << 8)
    laenge = ver_laenge & 0x03FF
    if laenge != len(paket):
        raise PaketFehler(f"Länge stimmt nicht: im Paket steht {laenge}, empfangen {len(paket)}")
    if crc16(paket[:10]) != (paket[10] | (paket[11] << 8)):
        raise PaketFehler("CRC-16 falsch")
    if crc32(paket[:-4]) != struct.unpack("<I", paket[-4:])[0]:
        raise PaketFehler("CRC-32 falsch")
    daten = paket[12:-4]
    return {
        "version": ver_laenge >> 10,
        "laenge": laenge,
        "cmd_typ": paket[3],
        "ist_antwort": bool(paket[3] & 0x20),   # Bit 5: 1 = Antwort-Paket
        "enc": paket[4],
        "seq": paket[8] | (paket[9] << 8),
        "cmd_set": daten[0] if len(daten) >= 2 else None,
        "cmd_id": daten[1] if len(daten) >= 2 else None,
        "nutzdaten": daten[2:] if len(daten) >= 2 else b"",
    }


class PaketSammler:
    """
    Setzt Pakete aus Bluetooth-Meldungen zusammen.

    Ein Paket kann über mehrere Bluetooth-Meldungen verteilt ankommen. Der
    Sammler puffert darum die Bytes und gibt nur vollständige Pakete zurück.

    Die Kamera schickt neben den 0xAA-Paketen auch Pakete, die mit 0x55
    beginnen (Q&A.md Zeile 106: ignorieren). Im Test vom 19.12.2026 kam bei
    der Osmo 360 II etwa eines pro Sekunde (47 Bytes), und sie enthielten
    manchmal mittendrin ein Byte 0xAA. Darum gilt ein 0xAA erst dann als
    Paketanfang, wenn die CRC-16 über den Kopf (12 Bytes) stimmt. Sonst wird
    ein Byte übersprungen und neu gesucht.
    """

    def __init__(self):
        self._puffer = bytearray()

    def fuettern(self, daten: bytes) -> list:
        """Nimmt neue Bytes entgegen und gibt eine Liste fertiger Pakete zurück."""
        self._puffer += daten
        fertig = []
        p = self._puffer
        while p:
            if p[0] != SOF:
                del p[0]                     # kein Paketanfang
                continue
            if len(p) < KOPF_LAENGE:
                break                        # Kopf noch nicht vollständig
            laenge = (p[1] | (p[2] << 8)) & 0x03FF
            if laenge < MIN_LAENGE or crc16(bytes(p[:10])) != (p[10] | (p[11] << 8)):
                del p[0]                     # zufälliges 0xAA, kein echter Kopf
                continue
            if len(p) < laenge:
                break                        # Rest des Pakets fehlt noch
            fertig.append(bytes(p[:laenge]))
            del p[:laenge]
        return fertig


# ---------------------------------------------------------------------------
# Nutzdaten der einzelnen Befehle
# ---------------------------------------------------------------------------

def nutzdaten_verbinden(geraete_id: int, mac: bytes, pruef_modus: int, pruef_code: int) -> bytes:
    """
    Verbindungsanfrage 0x0019, 33 Bytes (protocol_data_segment.md Zeile 28-37).

    geraete_id  eigene Kennung der Fernsteuerung (frei wählbar)
    mac         eigene Adresse, 6 Bytes
    pruef_modus 0 = Kamera entscheidet selbst, ob sie nachfragt
                1 = Kamera soll immer nachfragen (erste Kopplung)
    pruef_code  Zufallszahl, die die Kamera im Fenster anzeigt
    """
    return struct.pack(
        "<IB16sIBBH4s",
        geraete_id,
        len(mac),
        mac.ljust(16, b"\x00"),
        0,               # fw_version = 0 (keine Firmware-Angebote an uns)
        0,               # conidx, reserviert
        pruef_modus,
        pruef_code,
        b"\x00" * 4,     # reserviert
    )


def verbinden_lesen(nutzdaten: bytes) -> dict:
    """Liest eine Verbindungsanfrage, die von der Kamera kommt (gleicher Aufbau)."""
    if len(nutzdaten) < 29:
        raise PaketFehler("Verbindungsanfrage der Kamera zu kurz")
    geraete_id, mac_len, mac, _fw, _conidx, modus, code = struct.unpack("<IB16sIBBH", nutzdaten[:29])
    return {
        "geraete_id": geraete_id,
        "mac": mac[:min(mac_len, 16)],
        "pruef_modus": modus,
        "pruef_code": code,
    }


def nutzdaten_verbinden_antwort(geraete_id: int, rueckgabe: int = 0, kamera_nummer: int = 0) -> bytes:
    """Antwort auf die Verbindungsanfrage der Kamera, 9 Bytes (Zeile 39-43)."""
    return struct.pack("<IB4s", geraete_id, rueckgabe, bytes([kamera_nummer, 0, 0, 0]))


def nutzdaten_aufnahme(start: bool, geraete_id: int = 0x33FF0000) -> bytes:
    """
    Aufnahme steuern 0x1D03, 9 Bytes (protocol_data_segment.md Zeile 189-193).
    record_ctrl: 0 = starten, 1 = stoppen.

    Annahme: Die geraete_id 0x33FF0000 stammt aus dem DJI-Code
    (logic/command_logic.c Zeile 309 und 353). Die Doku erklärt nicht, was
    hier für die Osmo 360 / 360 II stehen muss.
    """
    return struct.pack("<IB4s", geraete_id, 0 if start else 1, b"\x00" * 4)


def nutzdaten_taste(tasten_code: int, ereignis: int = 0) -> bytes:
    """
    Tastendruck melden 0x0011, 4 Bytes (protocol_data_segment.md Zeile 90-106).
    tasten_code: 1 = Aufnahmetaste, 2 = QS-Taste (Modus), 3 = Schnappschuss
    ereignis:    0 = kurzer Druck, 1 = langer Druck (mode ist fest 1 = Ereignis)
    """
    return struct.pack("<BBH", tasten_code, 0x01, ereignis)


def nutzdaten_status_abo(modus: int = 3, frequenz: int = 20) -> bytes:
    """
    Kamerastatus abonnieren 0x1D05, 6 Bytes (Zeile 204-208).
    modus 3 = regelmässig + sofort bei Änderung; frequenz fest 20 (= 2 Hz).
    """
    return struct.pack("<BB4s", modus, frequenz, b"\x00" * 4)


def nutzdaten_gps(jahr, monat, tag, stunde_utc, minute, sekunde,
                  breite_grad, laenge_grad, hoehe_m,
                  tempo_nord_ms, tempo_ost_ms, tempo_abwaerts_ms,
                  genauigkeit_vertikal_mm=1000, genauigkeit_horizontal_mm=1000,
                  genauigkeit_tempo_cms=10, satelliten=12) -> bytes:
    """
    GPS-Daten 0x0017, 48 Bytes (protocol_data_segment.md Zeile 127-140).

    Umrechnung wie im DJI-Code (logic/gps_logic.c Zeile 517-572):
      Datum      jahr*10000 + monat*100 + tag
      Zeit       (stunde_utc + 8)*10000 + minute*100 + sekunde
      Länge      Grad * 10^7        Breite  Grad * 10^7
      Höhe       Millimeter
      Tempo      cm/s, getrennt nach Nord, Ost und abwärts (Kommazahl, float)
      Genauigkeit DJI-Standardwerte 1000 mm / 1000 mm / 10 cm/s

    Annahme: Die Stunde wird wie im DJI-Code einfach +8 gerechnet, auch wenn
    das Ergebnis über 23 liegt (z. B. 20 Uhr UTC -> 28). Die Doku sagt nicht,
    ob das so gewollt ist.
    """
    return struct.pack(
        "<iiiiifffIIII",
        jahr * 10000 + monat * 100 + tag,
        (stunde_utc + 8) * 10000 + minute * 100 + int(sekunde),
        int(laenge_grad * 1e7),
        int(breite_grad * 1e7),
        int(hoehe_m * 1000),
        tempo_nord_ms * 100.0,
        tempo_ost_ms * 100.0,
        tempo_abwaerts_ms * 100.0,
        genauigkeit_vertikal_mm,
        genauigkeit_horizontal_mm,
        genauigkeit_tempo_cms,
        satelliten,
    )


def gps_lesen(nutzdaten: bytes) -> dict:
    """Zerlegt GPS-Nutzdaten wieder in lesbare Werte (für Tests und Logs)."""
    (datum, zeit, laenge, breite, hoehe, nord, ost, ab,
     g_vert, g_hor, g_tempo, sat) = struct.unpack("<iiiiifffIIII", nutzdaten[:48])
    return {
        "datum": datum, "zeit": zeit,
        "laenge_grad": laenge / 1e7, "breite_grad": breite / 1e7,
        "hoehe_m": hoehe / 1000.0,
        "tempo_nord_cms": nord, "tempo_ost_cms": ost, "tempo_abwaerts_cms": ab,
        "genauigkeit_vertikal_mm": g_vert, "genauigkeit_horizontal_mm": g_hor,
        "genauigkeit_tempo_cms": g_tempo, "satelliten": sat,
    }


def status_lesen(nutzdaten: bytes) -> dict:
    """
    Liest die wichtigsten Felder der Status-Meldung 0x1D02
    (protocol_data_segment.md Zeile 218-240). Fehlen Bytes am Ende,
    werden nur die vorhandenen Felder zurückgegeben.
    """
    felder = {}
    if len(nutzdaten) >= 2:
        felder["modus"] = nutzdaten[0]
        felder["status"] = nutzdaten[1]
        felder["status_text"] = KAMERA_STATUS.get(nutzdaten[1], f"unbekannt (0x{nutzdaten[1]:02X})")
        felder["nimmt_auf"] = nutzdaten[1] in (0x03, 0x05)
    if len(nutzdaten) >= 7:
        felder["aufnahme_sekunden"] = nutzdaten[5] | (nutzdaten[6] << 8)
    if len(nutzdaten) >= 27:
        felder["rest_sekunden"] = struct.unpack("<I", nutzdaten[23:27])[0]
    if len(nutzdaten) >= 29:
        felder["schlafmodus"] = nutzdaten[28] == 3
    if len(nutzdaten) >= 31:
        felder["temperatur_warnung"] = nutzdaten[30]
    if len(nutzdaten) >= 38:
        felder["akku_prozent"] = nutzdaten[37]
    return felder


def hex_text(daten: bytes) -> str:
    """Bytes als lesbaren Hex-Text, z. B. 'AA 1B 00'."""
    return " ".join(f"{b:02X}" for b in daten)
