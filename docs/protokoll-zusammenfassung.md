# Protokoll-Zusammenfassung (DJI R SDK)

Stand: 19.12.2026. Die Abschnitte 1 bis 7 stammen aus der DJI-Doku und dem DJI-Code.
Was an der echten Kamera getestet ist, steht ganz unten unter «Testergebnis Osmo 360 II».

**Quelle:** https://github.com/dji-sdk/Osmo-GPS-Controller-Demo
(Stand vom 17.11.2025, Commit `92fe23e`). Dateiangaben wie
`protocol_data_segment.md:129` bedeuten: Datei und Zeile in diesem Repository.
Eine lokale Kopie liegt unter `referenz/dji-demo` (wird nicht hochgeladen).

**Kennzeichnung:**
- Ohne Markierung = steht klar in der DJI-Doku oder im DJI-Code.
- **Annahme** = steht dort nicht klar. Muss getestet werden.
- **Inoffiziell** = stammt aus Telemet oder DJI-Remote, nur als Hinweis.

---

## 1. Ablauf der Verbindung

| Schritt | Was passiert | Quelle |
|---|---|---|
| 1. Scan | Kamera am Werbe-Paket erkennen: Im Hersteller-Feld sind Byte 0 = `0xAA`, Byte 1 = `0x08`, Byte 4 = `0xFA`. | `Q&A.md:47-53`, `ble/ble.c:551-554` |
| 2. Verbinden | Normale BLE-Verbindung. Die Demo wählt die Kamera mit dem stärksten Signal (mindestens -80 dBm). | `ble/ble.c:52`, `ble/ble.c:636` |
| 3. MTU | Die Demo fragt direkt nach dem Verbinden eine grosse Paketgrösse an (500). | `ble/ble.c:225`, `ble/ble.c:684` |
| 4. Service suchen | Service `0xFFF0` mit zwei Characteristics (siehe unten). | `ble/ble.c:81-83`, `Q&A.md:9-12` |
| 5. Notify einschalten | Auf `0xFFF4` Notify aktivieren (Wert `0x0001` in den Descriptor schreiben). Danach wartet die Demo 2 Sekunden. | `ble/ble.c:780-798`, `logic/connect_logic.c:219` |
| 6. Handshake | Vier Pakete mit Befehl `0x0019`, siehe unten. | `protocol_data_segment.md:45-64` |
| 7. Status abonnieren | Befehl `0x1D05`, damit die Kamera ihren Status meldet. | `logic/key_logic.c:142` |
| 8. GPS senden | Sofort nach der Verbindung beginnen, nicht erst bei Aufnahme. | `Q&A.md:83-86` |

**Services und Characteristics**

| UUID | Richtung | Art |
|---|---|---|
| `0xFFF0` | – | Service |
| `0xFFF4` | Kamera → Fernsteuerung | Notify (muss eingeschaltet werden) |
| `0xFFF5` | Fernsteuerung → Kamera | Write |

Lange Schreibweise: `0000fff0-0000-1000-8000-00805f9b34fb` (ebenso `fff4`, `fff5`).
Nur Pakete beachten, die mit `0xAA` beginnen. Manche Kameras senden auch
Pakete mit `0x55`, diese ignorieren (`Q&A.md:23`, `Q&A.md:106`).

**Handshake (Befehl 0x0019)** – `protocol_data_segment.md:45-64`, `logic/connect_logic.c:308-394`

1. **Wir → Kamera:** Verbindungsanfrage mit einer Zufallszahl (`verify_data`).
   - `verify_mode = 1`: erste Kopplung, Kamera zeigt immer ein Fenster mit dem Code.
   - `verify_mode = 0`: Kamera schaut selbst nach, ob sie uns schon kennt.
     Kennt sie uns nicht, zeigt sie das Fenster trotzdem. Die Demo benutzt immer 0
     (`logic/key_logic.c:111`).
2. **Kamera → wir:** sofortige Antwort (`ret_code` 0 = OK). Die Demo wartet 1 Sekunde darauf.
3. **Kamera → wir:** eigene Anfrage mit `verify_mode = 2`. `verify_data = 0` heisst
   erlaubt, `1` heisst abgelehnt. Die Demo wartet bis zu 30 Sekunden (Benutzer muss
   an der Kamera bestätigen). In `device_id` steht das Kamera-Modell.
4. **Wir → Kamera:** Antwort-Paket (CmdType `0x20`) mit **derselben SEQ-Nummer**
   wie die Anfrage der Kamera, `ret_code = 0`. Bei Ablehnung: Verbindung trennen.

Als eigene Kennung benutzt die Demo `device_id = 0x12345678` und eine erfundene
Adresse `38:34:56:78:9A:BC` (`logic/key_logic.c:107-109`).

**Annahme:** Die Kamera merkt sich die Kopplung anhand der gesendeten Adresse
(`mac_addr`). Die Doku sagt nur «saved pairing history», nicht woran sie uns
wiedererkennt.

---

## 2. Aufbau eines Pakets

Quelle: `protocol.md:13-25`, `protocol/dji_protocol_parser.c` (Funktion `protocol_create_frame`).
Alle Zahlen: kleinstes Byte zuerst (little-endian).

| Position | Bytes | Feld | Inhalt |
|---|---|---|---|
| 0 | 1 | SOF | immer `0xAA` |
| 1 | 2 | Ver/Length | Bits 15–10 Version (0), Bits 9–0 Gesamtlänge des Pakets |
| 3 | 1 | CmdType | Bits 4–0: 0 = keine Antwort nötig, 1 = Antwort erwünscht, 2 = Antwort Pflicht. Bit 5: 0 = Befehl, 1 = Antwort |
| 4 | 1 | ENC | 0 = unverschlüsselt (die Demo sendet immer 0) |
| 5 | 3 | RES | reserviert, 0 |
| 8 | 2 | SEQ | Laufnummer. Die Antwort trägt dieselbe Nummer |
| 10 | 2 | CRC-16 | über Bytes 0–9 |
| 12 | 1 | CmdSet | Befehlsgruppe |
| 13 | 1 | CmdID | Befehl |
| 14 | n | Nutzdaten | je nach Befehl |
| Ende | 4 | CRC-32 | über alles davor |

Ein Paket ist also immer **16 Bytes + Nutzdaten** lang. Maximal 1023 Bytes (10 Bit Länge).

**Prüfsummen** (`utils/crc/custom_crc16.h:52`, `custom_crc32.h:52`):
- CRC-16: Standard-Verfahren (Polynom `0xA001`), aber Startwert `0x3AA3`.
- CRC-32: Standard-Verfahren (Polynom `0xEDB88320`), aber Startwert `0x3AA3` und ohne Umkehrung am Schluss.
- Nachgebaut in `tools/dji_protocol.py`. Die Tests vergleichen mit drei echten DJI-Paketen: alle stimmen.

**Beispiel aus der DJI-Doku** (`protocol_data_segment.md:165-183`): Kamera auf «Hyperlapse» schalten

```
AA 1B 00 01 00 00 00 00 05 00 57 EE 1D 04 00 00 33 FF 0A 01 47 39 36 F4 FA E1 D0

AA             Start
1B 00          Länge 27
01             Befehl, Antwort erwünscht
00             unverschlüsselt
00 00 00       reserviert
05 00          Laufnummer 5
57 EE          CRC-16
1D 04          CmdSet 0x1D, CmdID 0x04 (Modus wechseln)
00 00 33 FF    device_id
0A             Modus 0x0A = Hyperlapse
01 47 39 36    reserviert
F4 FA E1 D0    CRC-32
```

---

## 3. Befehle: Aufnahme und Kamerastatus

### Aufnahme starten/stoppen – Befehl 0x1D03
`protocol_data_segment.md:185-198`, `logic/command_logic.c:309-361`

| Position | Bytes | Feld | Inhalt |
|---|---|---|---|
| 0 | 4 | device_id | Die Demo sendet `0x33FF0000` |
| 4 | 1 | record_ctrl | **0 = starten, 1 = stoppen** |
| 5 | 4 | reserviert | 0 |

Antwort der Kamera: 1 Byte `ret_code` (0 = OK) + 4 Bytes reserviert.

Selbst berechnete Pakete (mit `tools/dji_protocol.py`, noch nicht an der Kamera geprüft):
```
Start (SEQ 1): AA 1B 00 01 00 00 00 00 01 00 55 2E 1D 03 00 00 FF 33 00 00 00 00 00 27 3E C9 A3
Stopp (SEQ 2): AA 1B 00 01 00 00 00 00 02 00 55 DE 1D 03 00 00 FF 33 01 00 00 00 00 FA 93 59 CB
```

**Annahme:** `device_id = 0x33FF0000` funktioniert auch bei der Osmo 360 II. Die Doku
erklärt den Wert nicht. Auffällig: Beim Modus-Wechsel benutzt DJI `0xFF330000`
(`command_logic.c:215`), bei der Aufnahme `0x33FF0000` (`command_logic.c:309`).

### Alternative: Aufnahmetaste melden – Befehl 0x0011 (von DJI empfohlen)
`protocol_data_segment.md:86-106`, `Q&A.md:94-98`

| Position | Bytes | Feld | Inhalt |
|---|---|---|---|
| 0 | 1 | key_code | `0x01` Aufnahmetaste, `0x02` QS-Taste (Modus), `0x03` Schnappschuss |
| 1 | 1 | mode | `0x01` = Ereignis melden |
| 2 | 2 | key_value | `0x00` kurzer Druck, `0x01` langer Druck |

Wirkt wie ein Druck auf den Auslöser der Kamera: läuft keine Aufnahme, startet sie,
sonst stoppt sie. Braucht keine `device_id`. Langer Druck auf die Aufnahmetaste
schickt die Kamera schlafen (`Q&A.md:27`).

### Kamerastatus – Befehle 0x1D05 (abonnieren) und 0x1D02 (Meldung)
`protocol_data_segment.md:200-240`

Abonnieren (wir → Kamera), 6 Bytes: `push_mode` (3 = regelmässig + bei jeder Änderung),
`push_freq` (nur 20 erlaubt = 2 Meldungen pro Sekunde), 4 Bytes reserviert.

Die Kamera schickt danach laufend Status-Pakete `0x1D02` (38 Bytes Nutzdaten). Wichtigste Felder:

| Position | Feld | Bedeutung |
|---|---|---|
| 0 | camera_mode | Modus, z. B. `0x01` Video, `0x38` Panorama-Video (Osmo 360) |
| 1 | camera_status | `0x00` Bildschirm aus, `0x01` bereit, `0x02` Wiedergabe, **`0x03` Aufnahme läuft**, `0x05` Vor-Aufnahme |
| 5 | record_time | Aufnahmedauer in Sekunden (2 Bytes) |
| 15 | remain_capacity | freier Speicher in MB (4 Bytes) |
| 23 | remain_time | restliche Aufnahmezeit in Sekunden (4 Bytes) |
| 28 | power_mode | 0 = normal, 3 = Schlafmodus |
| 30 | temp_over | 0 normal, 1 warm, 2 zu heiss für Aufnahme, 3 schaltet ab |
| 37 | camera_bat_percentage | Akku der Kamera in % |

Neuere Kameras (auch Osmo 360) schicken zusätzlich `0x1D06` mit dem Modus-Namen als
Text (`protocol_data_segment.md:298-309`).

Weitere dokumentierte Befehle: Version abfragen `0x0000`, Modus wechseln `0x1D04`,
Schlafmodus `0x001A`, Neustart `0x0016`.

---

## 4. GPS-Paket – Befehl 0x0017

`protocol_data_segment.md:123-146`, Umrechnung in `logic/gps_logic.c:517-572`

| Position | Bytes | Feld | Datentyp | Einheit / Umrechnung |
|---|---|---|---|---|
| 0 | 4 | year_month_day | int32 | Jahr×10000 + Monat×100 + Tag |
| 4 | 4 | hour_minute_second | int32 | (Stunde **+8**)×10000 + Minute×100 + Sekunde |
| 8 | 4 | gps_longitude | int32 | Länge in Grad × 10 000 000 |
| 12 | 4 | gps_latitude | int32 | Breite in Grad × 10 000 000 |
| 16 | 4 | height | int32 | Höhe in Millimeter |
| 20 | 4 | speed_to_north | float | Tempo Richtung Norden in cm/s |
| 24 | 4 | speed_to_east | float | Tempo Richtung Osten in cm/s |
| 28 | 4 | speed_to_wnward | float | Sinkgeschwindigkeit in cm/s (abwärts = positiv) |
| 32 | 4 | vertical_accuracy_estimate | uint32 | Genauigkeit Höhe in mm (Demo: fest 1000) |
| 36 | 4 | horizontal_accuracy_estimate | uint32 | Genauigkeit Position in mm (Demo: fest 1000) |
| 40 | 4 | speed_accuracy_estimate | uint32 | Genauigkeit Tempo in cm/s (Demo: fest 10) |
| 44 | 4 | satellite_number | uint32 | Anzahl Satelliten |

- **Grösse:** 48 Bytes Nutzdaten, **ganzes Paket 66 Bytes** (bestätigt durch die
  DJI-Testpakete in `test/test_gps.c`, Längenfeld `0x42`).
- **Wie oft:** DJI empfiehlt **10 Mal pro Sekunde**, sofort ab Verbindung (`Q&A.md:83-86`).
  Die Demo hat aber auch einen Test mit 1 Mal pro Sekunde (`Q&A.md:59`: `start_ble_packet_test(1)`).
  **Annahme:** 1 Mal pro Sekunde reicht für das Mimo-Dashboard. → Test mit dem PC-Skript.
- **Antwort:** nicht nötig. Die Demo sendet mit CmdType 0 und «Write without response»
  (`logic/command_logic.c:408-411`, `command_logic.c:127-129`).
- **Nur senden, wenn GPS gültig ist** (`logic/gps_logic.c:651`).
- **Warnung von DJI:** Erfundene GPS-Daten können im Dashboard falsch aussehen (`Q&A.md:55-59`).
  Unser Testskript sendet erfundene Daten. Zeigt Mimo Unsinn, ist das noch kein Beweis für einen Fehler.

**Tempo:** Es gibt kein Feld «Tempo» oder «Richtung». Die Kamera bekommt das Tempo
aufgeteilt in Nord und Ost. Umrechnung (`gps_logic.c:282-284`):
Nord = Tempo × cos(Kurs), Ost = Tempo × sin(Kurs).

**Offene Punkte zur Zeit:**
- **Annahme:** Die «+8» muss immer gerechnet werden (chinesische Zeit). Doku und Code
  machen es so, erklären es aber nicht. Der Code rechnet auch über 23 hinaus
  (20 Uhr UTC → 28), ohne das Datum anzupassen (`gps_logic.c:518`).
- **Inoffiziell:** Laut DJI-Remote speichert die Kamera die GPS-Zeit eine Stunde früher
  als UTC; Dateiname und Dashboard in Mimo benutzen die Uhr der Kamera
  (`referenz/dji-remote/docs/manual.md:482-487`).

---

## 5. Welche Daten kann das Protokoll an die Kamera senden?

Das Protokoll kennt genau **einen** Befehl für Messdaten: GPS Data Push `0x0017`.
Die vollständige Liste aller Befehle steht in `protocol.md:89-106` und
`protocol_data_segment.md` (alle Überschriften).

**Kann gesendet werden:**

| Wert | Wie |
|---|---|
| Position (Breite, Länge) | direkt |
| Höhe | direkt |
| Tempo | als Nord-/Ost-Anteil |
| Richtung (Kurs) | steckt im Nord-/Ost-Anteil |
| Steigen/Sinken | Sinkgeschwindigkeit |
| Datum und Zeit | direkt |
| GPS-Genauigkeit, Anzahl Satelliten | direkt |

**Annahme:** Route/Karte, Distanz, Höhenmeter und Steigung berechnet Mimo selbst aus
Position und Höhe. Dafür gibt es keine eigenen Felder.

**Ausdrücklich geprüft:**

| Wert | Feld im Protokoll? |
|---|---|
| Herzfrequenz | **Nein** |
| Trittfrequenz | **Nein** |
| Leistung (Watt) | **Nein** |
| Temperatur | **Nein** (`temp_over` ist nur die Überhitzungs-Warnung der Kamera, Richtung Kamera → wir) |
| G-Kraft / Beschleunigung | **Nein** |
| Distanz, Höhenmeter, Steigung | **Nein** (kein eigenes Feld) |

Das gilt für das **veröffentlichte** Protokoll. Ob die Kamera weitere,
nicht dokumentierte Befehle versteht, ist **unklar**.

**Lösung für Herzfrequenz, Trittfrequenz und Watt:** nachträglich über den
Garmin-Connect-Import in Mimo (funktioniert bei dir schon).
**Inoffiziell:** Telemet bestätigt diesen Weg: Die App erzeugt eine FIT-Datei, und
Mimo kann daraus Trittfrequenz und Leistung als Anzeigen darstellen
(`referenz/telemet/README.md:56` und `:111`).

---

## 6. Welche Kameras nennt die Doku?

| Modell | device_id | Quelle |
|---|---|---|
| Osmo Action 4 | `0xFF33` | `protocol_data_segment.md:9` |
| Osmo Action 5 Pro | `0xFF44` | `protocol_data_segment.md:10` |
| Osmo Action 6 | `0xFF55` | `protocol_data_segment.md:13` |
| **Osmo 360** | `0xFF66` | `protocol_data_segment.md:11` |
| Osmo Nano | noch nicht unterstützt | `protocol_data_segment.md:12` |

- **Osmo 360: ja**, mehrfach genannt (`README.md:11`, `README.md:31`, `protocol.md:5`),
  mit eigenen Modi `0x38`–`0x4A` (`protocol_data_segment.md:220`).
- **Osmo 360 II: nein.** Kommt in der ganzen Doku und im Code nicht vor. Der letzte
  Stand des Repositorys ist vom 17.11.2025. Auch Telemet und DJI-Remote nennen sie nicht.

**Annahme:** Die Osmo 360 II spricht dasselbe Protokoll, eventuell mit einer neuen
`device_id`. Das PC-Skript zeigt die `device_id` an, die die Kamera beim Handshake meldet.

---

## 7. Kritische Punkte für Garmin Connect IQ (nur markiert, nicht gelöst)

**a) Bonding / Verschlüsselung**
- Die Demo macht **kein** Bluetooth-Bonding und keine Verschlüsselung: alle Schreibvorgänge
  mit `ESP_GATT_AUTH_REQ_NONE` (`ble/ble.c:388`, `:420`, `:452`), kein Sicherheits-Code in `ble.c`.
- Das Paketfeld ENC ist immer 0 (`dji_protocol_parser.c`, `protocol_create_frame`).
- Die «Kopplung» ist nur der Handshake `0x0019` mit Bestätigung an der Kamera.
- **Inoffiziell:** DJI-Remote schreibt, die Kameras arbeiten ohne BLE-Verschlüsselung
  (`referenz/dji-remote/ble/ble.c:956-959`).
- Gut für Connect IQ. **Annahme:** gilt auch für die 360 II.

**b) Paketgrösse / MTU – grösstes Risiko**
- Paketgrössen: GPS **66 Bytes**, Verbindungsanfrage **51 Bytes**, Aufnahme 27, Antwort
  im Handshake 27, Status-Abo 24, Taste 22. Die Status-Meldung der Kamera hat 54 Bytes.
- Die Demo handelt eine grosse MTU aus (500) und schickt jedes Paket in einem Stück.
- **Annahme (in Phase 3 in der Garmin-Doku prüfen):** Connect IQ kann pro Schreibvorgang
  nur ca. 20 Bytes senden und die MTU nicht selbst vergrössern.
- **Unklar:** Nimmt die Kamera ein Paket an, das in mehreren Stücken ankommt? Die Doku
  sagt dazu nichts. → Das PC-Skript hat dafür einen Schalter «20-Byte-Stücke».
  Dieser Test entscheidet, ob das Projekt auf Garmin so möglich ist.

**c) Write with / without response**
- Mit Antwort («with response»): alle Befehle mit CmdType 1 oder 2, also Handshake,
  Aufnahme, Taste (`logic/command_logic.c:138-157`, `data/data.c:524`).
- Ohne Antwort («without response»): CmdType 0, also GPS, Status-Abo und unsere
  Handshake-Antwort (`command_logic.c:127-129`, `data/data.c:596`).
- Der GPS-Test in `test/test_gps.c` sendet aber «with response». **Annahme:** Die Kamera
  akzeptiert beides.

**d) Zeitkritische Abläufe**
- Kein Heartbeat in Doku oder Code gefunden.
- Wartezeiten der Demo: 1 s auf die erste Handshake-Antwort, 30 s auf die Bestätigung an
  der Kamera, 2 s Pause nach dem Einschalten von Notify, 5 s für normale Befehle.
- Die Kamera meldet ihren Status 2 Mal pro Sekunde → daran erkennt man, ob sie noch da ist.
- GPS 10 Mal pro Sekunde empfohlen; Garmin liefert Daten nur 1 Mal pro Sekunde (siehe Punkt 4).
- Im Schlafmodus der Kamera nichts mehr senden (`Q&A.md:31`). Beim Aufwachen trennt die
  Kamera kurz die Verbindung, die Fernsteuerung muss neu verbinden (`Q&A.md:34`).
- Aufwecken geht nur mit einem eigenen Werbe-Paket (`protocol_data_segment.md:327-344`).
  **Annahme:** Das kann Connect IQ nicht (die Uhr kann nur suchen und verbinden).

**e) Weitere Punkte**
- Erkennen der Kamera beim Scan braucht das Hersteller-Feld. **Annahme:** In Connect IQ lesbar.
- Bei mehr als einem Notify-Paket hintereinander muss die App Pakete zusammensetzen und
  `0x55`-Pakete überspringen.

---

## Offene Fragen und Tests

| Nr. | Frage | Test |
|---|---|---|
| 1 | Spricht die Osmo 360 II dieses Protokoll? | PC-Skript: Scan + Handshake |
| 2 | Welche `device_id` meldet die 360 II? | Wird beim Handshake angezeigt |
| 3 | Funktioniert Start/Stopp mit `0x1D03`? Sonst mit Taste `0x0011`? | PC-Skript Menü 3/4 und 7 |
| 4 | Reicht GPS 1 Mal pro Sekunde für Karte und Dashboard in Mimo? | PC-Skript Menü 5, dann Mimo |
| 5 | Nimmt die Kamera Pakete in 20-Byte-Stücken an? | PC-Skript Menü 8, dann alles wiederholen |
| 6 | Stimmt die Zeit im Video (+8 Stunden)? | Aufnahme mit GPS, Zeit in Mimo prüfen |
| 7 | Gibt es nicht dokumentierte Befehle für Herzfrequenz usw.? | Nur mit Mitschnitt der Mimo-App klärbar (später, falls gewünscht) |

---

## Testergebnis Osmo 360 II (19.12.2026)

Test mit `tools/auto_test.py` am PC (Windows, bleak). Log: `mitschnitte/osmo_test_20261219_115741.log`
(nur lokal). Die Zeilen unten sind Beobachtungen aus diesem einen Test.

| Punkt | Ergebnis |
|---|---|
| Protokoll | Die Osmo 360 II versteht das DJI-R-SDK-Protokoll. |
| Version (Befehl `0x0000`) | «OSMO360II SDK-v0.104-00.00.01.07» |
| Werbe-Paket | Name «OSMO360». Hersteller-Daten `0x08AA`, an Stelle 2 steht `0xFA` (wie in der Doku). |
| device_id | Die Kamera meldet `0x0000FF33`. Das ist in der DJI-Liste die Osmo Action 4, **nicht** `0xFF66`. Die Kennung taugt also nicht, um das Modell sicher zu erkennen. |
| Erste Kopplung | **`verify_mode = 0` funktioniert** (Telemet 0.1.31 auf Samsung S25 Ultra: gekoppelt, Akku sichtbar, 9.7 Pakete/s). **`verify_mode = 1` funktioniert** (PC-Skript: Kamera zeigt den Code, Nutzer bestätigt). **Korrektur:** Die frühere Aussage «geht nur mit 1» war falsch. Im PC-Test lehnte die Kamera mit Modus 0 zweimal nach ca. 20 s ab, aber auch der erste Versuch mit Modus 1 wurde so abgelehnt. **Ursache (vom Nutzer bestätigt):** Der Code an der Kamera wurde in diesen Versuchen nicht bestätigt. Die Kamera wartet etwa 20 Sekunden und lehnt dann ab. |
| Wieder verbinden | Nach der ersten Kopplung nimmt die Kamera auch mit `verify_mode = 1` nach ca. 3 s an, ohne Code. |
| Wartezeit | Ohne Bestätigung lehnt die Kamera nach ca. 20–23 s selbst ab. |
| 20-Byte-Stücke | Funktionieren vollständig: Anmeldung, Aufnahme Start/Stopp (Antwort «OK»), 60 GPS-Pakete. |
| GPS-Takt | 1 Paket pro Sekunde reicht. In Mimo erscheint das Dashboard (Höhe, Tempo, Richtung, Distanz). |
| Aufnahme `0x1D03` | Funktioniert mit `device_id = 0x33FF0000`. Die Antwort kommt 1,5–2,3 s nach dem Start-Befehl und ist kürzer als in der Doku: nur 1 Byte (`00` = OK), ohne die 4 reservierten Bytes. |
| Status-Abo `0x1D05` | Die Kamera antwortet darauf (Doku: keine Antwort) und meldet danach 2 Mal pro Sekunde den Status (`0x1D02`, Paket 56 Bytes) sowie `0x1D06` mit dem Modus-Namen («PANO VIDEO»). |
| Abfrage der Kamera | Direkt nach der Anmeldung fragt die Kamera **uns** nach der Version (`0x0000`, Antwort Pflicht). Wir haben nicht geantwortet, es ging trotzdem. |
| Fremdpakete | Die Kamera schickt ca. 1 Mal pro Sekunde ein Paket, das mit `0x55` beginnt (47 Bytes), schon vor der Anmeldung. Laut `Q&A.md:106` ignorieren. |
| Herzfrequenz usw. | Weiterhin nur über den Garmin-Connect-Import in Mimo. |
| Zeit (+8 Stunden) | Das PC-Skript sendete die Stunde als **UTC + 8**, so wie der DJI-Code (Log: um 11:58:02 Lokalzeit = 10:58:02 UTC stand im Paket `185802`). Mimo zeigte die Uhrzeit korrekt als Lokalzeit an (11:59:39, Beobachtung des Nutzers). Die Regel «UTC + 8 senden» stimmt also für die 360 II. **Einschränkung:** Nur ein Test, im Winter (Schweiz = UTC + 1). Nicht geprüft: ein Test über Mitternacht (Stunde über 23) und ob Mimo die Zeit aus dem GPS-Paket oder aus der Uhr der Kamera nimmt. |

**Korrektur zu «keine Antwort auf Aufnahme stoppen» (Durchgang A):** Die Antwort der Kamera
kam an (im Log als «RX roh» um 11:59:04.170 sichtbar, `ret_code` 0). Unser Skript hat sie
verloren: Ein `0x55`-Paket enthielt zufällig ein Byte `0xAA`, und der Paket-Sammler hielt das
für einen Paketanfang. Die Trennung danach machte das Skript selbst (Ende des Durchgangs).
Behoben: Der Sammler prüft jetzt zuerst die CRC-16 des Kopfs (`tools/dji_protocol.py`,
mit Test). Dasselbe muss die Garmin-App tun.

**Folgen für die Garmin-App**
- Die Garmin-App sendet seit 19.12.2026 zuerst `verify_mode = 0`, nur bei der ersten Kopplung oder nach Ablehnung `1`, mit eigener gespeicherter Kennung (siehe `garmin/README.md`). Vorher immer `1`.
  Wichtig ist, den Code an der Kamera innert ca. 20 s zu bestätigen.
  **Annahme:** Die Kamera erkennt uns an `device_id` + `mac_addr` der Anfrage wieder.
  Die App muss darum immer dieselben Werte senden.
- Beim Empfang `0x55`-Pakete überspringen und den Kopf per CRC-16 prüfen.
- Antworten können kürzer sein als in der Doku. Nur das erste Byte (`ret_code`) auswerten.

**Erledigte offene Fragen:** Nr. 1 bis 5 aus der Tabelle oben sind mit «ja» beantwortet
(Nr. 2: `0xFF33`). Nr. 6 (Zeit im Video) ist für die 360 II wohl erledigt: «UTC + 8» senden,
Mimo zeigt die Lokalzeit richtig (siehe Zeile «Zeit» oben). Offen bleibt Nr. 7 (nicht
dokumentierte Befehle).
