# Garmin-Notizen (Connect IQ)

Stand: 19.12.2026

## 1. Umgebung auf dem PC (geprüft am 19.12.2026)

| Was | Stand |
|---|---|
| Connect IQ SDK | **9.3.1**, vom Nutzer installiert (Stand am Abend des 19.12.2026) |
| Geräte-Dateien Fenix 8 / Edge 1050 | vorhanden (`fenix8solar51mm`, `edge1050`) |
| Java | vorhanden (OpenJDK 17) |
| Visual Studio Code | vorhanden, Garmin-Erweiterung «Monkey C» fehlt |
| developer_key | RSA 4096 Bit, liegt **ausserhalb** des Repositorys: `C:\Users\<Name>\.osmolink\garmin_developer_key.der` (und `.pem`) |

Anleitung zur Installation: `garmin/README.md`.

## 2. Referenz: garmin_connect_dji

Quelle: https://github.com/H8361/garmin_connect_dji (Stand `dc3b38e` vom 19.12.2026),
lokale Kopie in `referenz/garmin-dji` (am 19.12.2026 erneut geprüft: kein neuerer Stand).
Datenfeld, das eine Osmo Action 4 startet/stoppt.
Hinweis zu den Quellen unten: `CameraClient.mc` und `DjiProtocol.mc` liegen in
`shared/source/`. Die Zeilennummern stammen aus der ersten Auswertung und können
leicht abweichen.
Laut README auf Forerunner 255 + Osmo Action 4 getestet. GPS sendet es nicht.

**Lizenz:** MIT (`LICENSE`). Code darf übernommen werden, wenn der Lizenztext mitgeliefert
wird. Wir haben **keinen Code kopiert**, nur die Lösungswege übernommen (unten).

| Thema | Wie die Referenz es löst | Quelle |
|---|---|---|
| Einstiegsklasse | Ein Datenfeld braucht eine `AppBase`-Klasse als Einstieg, die das Feld zurückgibt. Das Datenfeld direkt als Einstieg stürzt ab. | `README.md` «pitfalls» Nr. 4, `datafield/source/DJIControlApp.mc` |
| Kein Timer | Datenfelder dürfen `Toybox.Timer` nicht benutzen. Der Takt kommt aus `compute()` (1 Mal pro Sekunde). | `README.md` «pitfalls», `CameraClient.mc:148-150` |
| Profil | `registerProfile` mit Service FFF0, FFF4 (mit CCCD-Descriptor) und FFF5. Erst nach dem Rückruf `onProfileRegister` scannen. | `CameraClient.mc:213-219`, `:300-309` |
| Scan | `setScanState(SCANNING)`, in `onScanResults` jedes Ergebnis prüfen. Garmin liefert die Hersteller-Nummer getrennt (`:companyId` = 0x08AA), die Daten beginnen danach, `0xFA` steht an Stelle 2. | `CameraClient.mc:376-420` |
| Verbinden | `pairDevice(scanResult)`, dann Rückruf `onConnectedStateChanged`. Kein Bonding. `SECURE_PAIR_BOND` verhinderte bei ihnen die Verbindung. | `CameraClient.mc:199-201`, `:498` |
| Notify | CCCD-Descriptor von FFF4 holen und `[0x01, 0x00]b` schreiben. Erst nach dem Rückruf `onDescriptorWrite` weiter schreiben, sonst Fehler «Operation already in Progress». | `CameraClient.mc:578-593` |
| 20-Byte-Grenze | Ein Schreibvorgang darf höchstens 20 Bytes haben, sonst wirft Garmin `InvalidRequestException`. Pakete werden in 20-Byte-Stücke geteilt. | `CameraClient.mc:40-41`, `:796-811` |
| Schreib-Warteschlange | Immer nur ein Schreibvorgang gleichzeitig. Das nächste Stück wird im Rückruf `onCharacteristicWrite` gesendet. Schutz: Kommt 3 s kein Rückruf, geht es trotzdem weiter. | `CameraClient.mc:814-863`, `:964-969` |
| Schreibart | Alles «with response». Ein Schreibvorgang «without response» liess den Forerunner 255 abstürzen. | `CameraClient.mc:748-750` |
| Anmeldung | Erste Kopplung `verify_mode = 1`, danach 0 (merkt sich das in `Storage`). Code ist fest 0. | `CameraClient.mc:595-600` |
| Empfang | Bytes sammeln, nach `0xAA` suchen, Länge lesen, CRC-16 und CRC-32 prüfen. Setzt also Stücke zusammen. | `shared/source/DjiProtocol.mc` Klasse `DjiFrameParser` |
| Status-Abo | Eingeschaltet. Kommentare berichten aber von Abstürzen des Forerunner 255 bei den 56-Byte-Status-Paketen. | `CameraClient.mc:50-54` |
| Pause | Aufnahme läuft bei Pause weiter (keine neuen Dateien). | `README.md` «Pause-proof» |
| Dateiname | Die `.PRG`-Datei braucht einen kurzen Namen (höchstens 8 Zeichen + `.PRG`), sonst löscht die Uhr sie still. | `README.md` «pitfalls» Nr. 1 |
| Schlüssel | Der developer_key muss RSA 4096 Bit sein, sonst lehnen neuere Geräte die App still ab. | `README.md` «pitfalls» Nr. 2 |
| Geräte-IDs Fenix 8 | `fenix843mm`, `fenix847mm`, `fenix8pro47mm`, `fenix8solar47mm`, `fenix8solar51mm` (laut Referenz mit SDK 9.3.0 geprüft). Edge 1050 fehlt dort. | `datafield/manifest.xml` |
| Absturz-Protokoll | `CIQ_LOG.YML` auf dem Gerät. | `README.md` |

## 3. Entscheidungen für OsmoLink

| Thema | Entscheidung | Grund |
|---|---|---|
| verify_mode | Immer 1, kein Versuch mit 0. | Am PC getestet: erste Kopplung (Code) und Wiederverbinden (ca. 3 s, ohne Code). **Korrektur 19.12.2026:** Modus 0 funktioniert auch (Telemet auf dem Handy). Die frühere Begründung «0 wird abgelehnt» war falsch; der Code wurde an der Kamera nicht bestätigt (vom Nutzer bestätigt). Die Kamera wartet etwa 20 Sekunden und lehnt dann ab. |
| Eigene Kennung | Gleich wie im PC-Skript (`0x12345678`, `38:34:56:78:9A:BC`). | Einzige getestete Werte. **Annahme:** Die Kamera erkennt uns nur an diesen Werten. Dann kennt sie die Garmin-Geräte schon vom PC-Test und fragt evtl. nicht nach dem Code. |
| Schreibart | Alles «with response», auch GPS. Abweichung von deiner Vorgabe «GPS ohne Antwort». | Die Referenz meldet Abstürze mit «without response». Die Warteschlange braucht den Rückruf. DJI sendet GPS im eigenen Test auch «with response» (`test/test_gps.c`). **Annahme:** Die 360 II nimmt GPS in Stücken «with response» an (am PC war GPS «without response»). |
| GPS-Stau | Höchstens ein GPS-Paket in der Warteschlange. Ist das letzte noch nicht draussen, wird das neue weggelassen. | 66 Bytes = 4 Schreibvorgänge pro Sekunde. So kann sich nichts aufstauen. |
| Status-Abo | Weggelassen. | Spart Funkverkehr, vermeidet das Absturz-Risiko der Referenz. Folge: Das Feld weiss nur aus der Antwort auf Start/Stopp, ob die Kamera aufnimmt. |
| Aufnahme bei Pause | Läuft weiter (Vorschlag, bitte bestätigen). | Sonst entstehen bei jeder Pause neue Dateien. |
| Tempo-Richtung | Aus der Bewegung zwischen zwei Positionen berechnet. | `currentHeading` ist bei der Uhr die Kompass-Richtung des Handgelenks (**Annahme**), nicht die Fahrtrichtung. |
| Sinkgeschwindigkeit | Immer 0. | So im PC-Test gesendet und von Mimo akzeptiert. |
| Satelliten | Fest 12. | Connect IQ liefert die Anzahl nicht. So im PC-Test gesendet. |

## 4. Offene Risiken

1. **Empfang in Stücken:** Unklar, wie Garmin Meldungen über 20 Bytes liefert (ganz, in
   Stücken oder abgeschnitten). Für die Anmeldung brauchen wir die 51-Byte-Anfrage der
   Kamera vollständig. Die Referenz setzt Stücke zusammen und funktioniert laut README auf
   dem Forerunner 255. Bei abgeschnittenen Meldungen scheitert die Anmeldung («Fehler Anmeldung»).
2. **Speicher:** Limit für Datenfelder laut SDK: 128 KB auf Fenix 8 Solar 51 mm und auf
   Edge 1050. Der Bedarf im Betrieb ist noch **nicht gemessen**.
3. **Edge 1050:** Geräte-ID `edge1050` ist bestätigt (SDK 9.3.1).
4. **Gebaut, aber nicht am Gerät getestet:** Das Datenfeld baut für beide Geräte, die
   6 Tests laufen im Simulator. Bluetooth lässt sich im Simulator nicht mit der Kamera prüfen.

## 5. Ergänzungen (19.12.2026)

**Status der Kamera (Akku, Aufnahmezeit)**
- Die Doku erlaubt nur eine Frequenz: `push_freq = 20` (2 Mal pro Sekunde),
  `protocol_data_segment.md:207`. Langsamer geht nur mit `push_mode = 1` («einmal melden»).
- Umsetzung: Das Feld fragt alle 5 Sekunden einmal ab (`push_mode = 1`).
  **Annahme:** `push_mode = 1` funktioniert an der 360 II (am PC wurde nur Modus 3 getestet).
- Kommt auf 3 Abfragen keine Antwort, schaltet das Feld auf Modus 3 (dauernd, 2 Mal pro Sekunde).
  Kommt auch dann 60 Sekunden nichts, zählt das Feld die Aufnahmezeit selbst
  (ab bestätigtem Start) und zeigt «Akku -- %».

**Warnung mit Vibration/Ton**
- `Toybox.Attention` wird im Feld benutzt, mit Prüfung `has :vibrate` / `has :playTone`.
- Die Referenz benutzt `Attention.vibrate` in einem Datenfeld (Forerunner 255), siehe
  `referenz/garmin-dji/datafield/source/DJIControlField.mc:77`. Ob Ton auf dem Edge 1050
  aus einem Datenfeld geht, ist **unklar** → Test am Gerät.

**Gemeinsamer Teil für eine spätere Geräte-App**
- `garmin/shared/source` (Protokoll + Bluetooth) hängt nicht vom Datenfeld ab.
  Eine App bindet ihn über ihre eigene `monkey.jungle` ein und ruft `tick()` aus einem Timer auf.
- Ein «Barrel» (Garmin-Bibliothek) wäre auch möglich, bringt hier aber noch keinen Vorteil.

**Noch offen, bis das SDK installiert ist (nicht geraten):**
- Kann ein Datenfeld auf dem Edge 1050 auf Tippen reagieren?
- Welche App-Typen unterstützen Fenix 8 und Edge 1050?
- Speicherlimit für Datenfelder je Gerät.
- Genaue Geräte-IDs.

## 6. Installation des SDK: Was ohne Anmeldung geht (geprüft am 19.12.2026)

| Teil | Ohne Anmeldung abrufbar? | Wie geprüft |
|---|---|---|
| SDK Manager (ZIP) | Ja, technisch. Auf der Garmin-Seite steht davor aber der Knopf «Accept & Download» (Lizenz). | Abruf der Datei: Antwort 200 |
| Liste der SDK-Versionen | Ja. Neueste Version: 9.3.1 vom 08.12.2026. | `sdks.json`: Antwort 200 |
| Geräte-Dateien (Fenix 8, Edge 1050) | **Nein.** | Abruf der Geräte-Liste ohne Anmeldung: Antwort 401 (nicht erlaubt) |

Folge: Ohne Geräte-Dateien kann der Compiler nichts bauen. Darum wurde **nichts
installiert**. Die Lizenz von Garmin muss der Nutzer selbst annehmen, und die
Anmeldung im SDK Manager muss er selbst machen. Anleitung: `garmin/README.md`.

## 7. Zweite Auswertung der Referenz (19.12.2026)

| Thema | Beobachtung in der Referenz | Folge für OsmoLink |
|---|---|---|
| Aufbau | Gemeinsamer Teil `shared/source` (Protokoll + Bluetooth), dazu `datafield` und eine eigene Test-App `testapp`. Die Test-App benutzt einen Timer (100 ms), das Datenfeld `compute()`. | Gleicher Aufbau bei uns: `garmin/shared/source` kennt weder Datenfeld noch Aktivität. |
| Wiederverbinden | Zuerst `getBondedDevices()` durchsuchen und direkt neu verbinden, sonst scannen. `unpairDevice` wird nie aufgerufen. | Wir scannen nach einem Abbruch neu und rufen vorher `unpairDevice` auf. **Annahme:** Das ist sauberer; nicht getestet. |
| Schlafende Kamera | Schläft die Kamera, sendet die Referenz statt `0x1D03` die Aufnahmetaste `0x0011` (weckt und startet). | Bei uns **nicht** eingebaut. An der 360 II ist nicht getestet, ob `0x1D03` eine schlafende Kamera startet. Risiko, siehe Abschnitt 4. |
| ByteArray | Die Referenz schreibt, ein ByteArray habe keinen Zugriff mit `[i]`, und kopiert darum Byte für Byte. | Unser Code benutzt `[i]` auf ByteArrays. **Annahme:** Das ist erlaubt (so in der Garmin-Doku beschrieben). Zeigt sich beim ersten Bauen. |
| Anmeldung | Erste Kopplung `verify_mode = 1`, danach 0. | Unverändert: Wir senden immer 1 (am PC getestet). |

## 8. Stand des Entwurfs (19.12.2026, weiterhin nicht gebaut)

- Anmeldung mit Countdown: Nach 3 Sekunden zeigt das Feld «An Kamera OK 17s» und
  darunter «Code 1234». Lehnt die Kamera ab, versucht das Feld es nach 10 Sekunden
  von selbst wieder.
- Start/Stopp mit der Aktivität: Start-Taste startet die Aufnahme, Stopp-Taste stoppt sie.
  Bei Auto-Pause läuft die Aufnahme weiter. **Achtung:** Wer die Aktivität mit der
  Stopp-Taste anhält und später fortsetzt, bekommt zwei Videodateien.
- Speicherlimit: weiterhin nicht nachgesehen (steht in den Geräte-Dateien des SDK).
  Vorsorge im Code: Empfangspuffer wird laufend geleert, höchstens 6 Pakete in der
  Warteschlange, Pakete über 256 Bytes werden verworfen.
- Bau-Skript `garmin/bauen.bat` ist geschrieben, aber nicht ausprobiert.
