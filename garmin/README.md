# garmin – Connect-IQ-Datenfeld «OsmoLink»

**Stand 19.12.2026 (Tag `phase-2-prototyp`):** Das SDK 9.3.1 ist installiert. Das Datenfeld
**baut** für `fenix8solar51mm` (Fenix 8 Solar 51 mm) und `edge1050` (Edge 1050). Die 6 Tests
laufen im Simulator ohne Fehler. Der Bau läuft ohne Warnungen. Im Simulator zeigt das Feld
auf beiden Geräten «Suche Kamera» (Edge 1050: ganze Seite mit 1 Feld geprüft, kein Absturz,
15,8 von 124,5 kB Speicher).
**Noch NICHT getestet:** auf der echten Uhr, auf dem Edge und mit der Kamera.

| Ordner / Datei | Inhalt |
|---|---|
| `shared/source/DjiProtokoll.mc` | Paketaufbau und Prüfsummen (aus `tools/dji_protocol.py` übertragen) |
| `shared/source/Kamera.mc` | Bluetooth: suchen, verbinden, anmelden, Warteschlange, Aufnahme, Status |
| `datenfeld/source/OsmoLinkApp.mc` | Einstieg des Datenfelds |
| `datenfeld/source/OsmoFeld.mc` | Anzeige, GPS-Paket, Start/Stopp mit der Aktivität, Warnung |
| `datenfeld/source/DjiTest.mc` | Tests mit den Paketen aus der DJI-Demo (laufen im Simulator) |
| `datenfeld/manifest.xml` | Geräte-Liste und Berechtigung Bluetooth |
| `bauen.bat` | Baut das Datenfeld für ein Gerät |

Der Ordner `shared` ist vom Datenfeld getrennt. Eine spätere eigene Geräte-App
(Fernbedienung ohne Aktivität) kann ihn unverändert mitbenutzen: Sie ruft `tick()`
aus einem Timer auf und `setzeSoll(true/false)` beim Tastendruck.

## Schlüssel

Der Schlüssel zum Signieren liegt **ausserhalb** des Repositorys:

```
C:\Users\<dein Name>\.osmolink\garmin_developer_key.der
C:\Users\<dein Name>\.osmolink\garmin_developer_key.pem
```

Bitte den Ordner `.osmolink` sichern (z. B. USB-Stick). Dort liegt auch der Schlüssel
der Handy-App. Geht der Schlüssel verloren, kann eine spätere Version die installierte
App nicht mehr ersetzen.

## Einmalig: Connect IQ SDK installieren (erledigt am 19.12.2026)

Dafür brauchst du ein Garmin-Konto (dasselbe wie für Garmin Connect geht).

1. Im Browser öffnen: https://developer.garmin.com/connect-iq/sdk/
2. «Accept & Download» für **Windows** wählen. Es lädt den «SDK Manager» als ZIP-Datei.
3. Die ZIP-Datei entpacken (z. B. nach `C:\Garmin\sdkmanager`) und `sdkmanager.exe` starten.
4. Mit dem Garmin-Konto anmelden.
5. Reiter **SDK**: bei der neuesten Version (oberste Zeile, 9.3.1 oder neuer) auf das
   Download-Symbol klicken und danach «Set as current SDK» wählen.
6. Reiter **Devices**: nach `fenix 8` suchen und **alle** fēnix-8-Einträge herunterladen.
   Dann nach `Edge 1050` suchen und herunterladen.
7. SDK Manager schliessen und Claude sagen: «SDK ist installiert».

Claude liest danach die genauen Geräte-IDs und das Speicherlimit aus dem SDK, baut
die App für beide Geräte, behebt die Fehler und testet im Simulator.

Nicht nötig, aber praktisch: In Visual Studio Code die Erweiterung «Monkey C» von
Garmin installieren. Damit lässt sich der Simulator starten.

## Bauen

```
garmin\bauen.bat fenix8solar51mm
garmin\bauen.bat edge1050
```

Ergebnis: `garmin\bin\<Gerät>\OSMOLINK.PRG`. Der Ordner `bin` ist nicht im Repository.
Die Geräte-IDs stehen in `datenfeld/manifest.xml` und sind gegen das SDK 9.3.1 geprüft.

| Gerät | ID | Anzeige | Speicher für Datenfelder | Grösse der .PRG |
|---|---|---|---|---|
| Fenix 8 Solar 51 mm | `fenix8solar51mm` | 280 × 280, MIP | 128 KB | ca. 16 KB |
| Edge 1050 | `edge1050` | 480 × 800 | 128 KB | ca. 28 KB |

Die Grösse der Datei ist nicht der Speicherbedarf im Betrieb. Der ist noch **nicht gemessen**.

Tests im Simulator: Simulator starten, mit `monkeyc ... -t` bauen, dann
`monkeydo <Datei> fenix8solar51mm /t`. Im Testlauf erscheint «OSMO Fehler: BLE Profil».
Im normalen Lauf erscheint die Meldung nicht (**Annahme:** Der Testlauf meldet das
Bluetooth-Profil mehrmals an).

## Auf das Gerät bringen

1. Uhr oder Edge per USB anschliessen.
2. Die passende Datei in den Ordner `GARMIN\APPS` des Geräts kopieren
   (Uhr: `garmin\bin\fenix8solar51mm\OSMOLINK.PRG`, Edge: `garmin\bin\edge1050\OSMOLINK.PRG`). Den Namen nicht
   ändern: Bei längeren Namen löscht das Gerät die Datei ohne Meldung.
3. Gerät sicher auswerfen, Kabel abziehen.
4. In einem Aktivitätsprofil (z. B. Rad) eine Datenseite bearbeiten und unter
   «Connect IQ» das Feld «OsmoLink» wählen. Am besten ein grosses Feld (1 oder 2 Felder pro Seite).

Stürzt das Feld ab, steht der Grund im Ordner `GARMIN\APPS\LOGS` auf dem Gerät, in einer
Datei, die mit `CIQ_LOG` beginnt (**Annahme**, am Gerät noch nicht nachgesehen; die Referenz
nennt `CIQ_LOG.YML`).

Eigene Meldungen des Felds (Zeilen mit «OSMO …»: Start, Scan, jedes gefundene Gerät,
Verbindung, Fehler): Dafür muss im Ordner `GARMIN\APPS\LOGS` die Datei `OSMOLINK.TXT`
liegen. Achtung: Windows blendet Endungen aus. Eine im Explorer angelegte «OSMOLINK.TXT»
heisst in Wahrheit `OSMOLINK.TXT.txt` und bleibt leer (so passiert am 19.12.2026).
Dass die Uhr in die richtig benannte Datei schreibt, ist noch **nicht bestätigt**.

Die Uhr zeigt die Datei `OSMOLINK.PRG` nach dem Laden nicht mehr im Ordner `APPS` an.
Das Feld ist trotzdem installiert.

## Erster Test auf der Fenix 8 Solar 51 mm (19.12.2026): Kamera nicht gefunden

- Die Uhr fragte «Unknown Ble wird eine offene Verbindung verwenden». Danach nur
  «Suche Kamera» oder «KEINE AUFNAHME». Ursache noch **offen**, es gab kein Log.
- Im Simulator kam der Rückruf «Profil angemeldet» nie. Der Code wartete darauf bis zu
  10 Minuten, bevor er scannte. Ob das auf der Uhr auch so war, ist **nicht bekannt**.
  Jetzt scannt das Feld nach 5 Sekunden auch ohne Rückruf.
- Erkennung breiter: Name enthält «OSMO», oder Hersteller 0x08AA, oder Dienst FFF0, oder
  dasselbe aus den Rohdaten gelesen. Die Referenz sucht den Namen «Osmo» (mit Kleinbuchstaben,
  passt nicht auf «OSMO360») oder dieselben Hersteller-Daten wie wir bisher.
  Risiko: Auch ein fremdes Gerät mit Dienst FFF0 würde als Kamera gelten.
- Unter «Suche Kamera» steht jetzt z. B. «Scan: 42 / 7 Ger.» (Scan-Ergebnisse / verschiedene Geräte).
- Im Garmin-Forum gibt es Berichte, dass die Fenix 8 Werbedaten leer liefert
  (unbestätigte Fehlerberichte anderer Entwickler). Das Log zeigt, ob das hier zutrifft.
- Ob sich der Text «Unknown Ble» ändern lässt, ist **nicht bekannt**.

## Zweiter Test auf der Fenix 8 (19.12.2026, mit Log)

- Das Log funktioniert: Die Uhr schreibt in `GARMIN\APPS\LOGS\OSMOLINK.TXT`.
- Das Feld läuft erst, wenn die Aktivität gestartet ist (Beobachtung des Nutzers).
- Der Rückruf «Profil angemeldet» kommt auf der Uhr nach 1 Sekunde (Status 0). Der Scan startet.
- Die Uhr liefert Werbedaten **nicht leer**: Rohdaten, Hersteller-Daten und Dienste sind da.
  Namen fehlen bei Geräten, deren Name der PC nur im aktiven Scan sieht (**Annahme:** Die Uhr
  liefert die Scan-Antwort nicht mit).
- In gut 4 Minuten: 164 Ergebnisse, 6 verschiedene Geräte, **die Kamera war nicht dabei**
  (kein Paket mit Hersteller 0x08AA). Die 6 Geräte: Govee-Lampe, ein Gerät mit Dienst FDF7,
  ein Garmin-Gerät (Hersteller 0x0087), zwei weitere Geräte mit Namen (eines mit Dienst FF09),
  ein Samsung-Gerät.
- Ein PC-Scan kurz danach sah die Kamera ebenfalls nicht. Ob sie während des Uhren-Tests
  geworben hat, ist darum **offen**. Nächster Schritt: PC-Scan und Uhren-Test gleichzeitig.
- Nach ca. 4 Minuten kamen keine neuen Scan-Ergebnisse mehr (Zähler blieb bei 164). Grund **offen**.

## Dritter Test (19.12.2026): PC sieht die Kamera, die Uhr nicht

- PC-Scan direkt vor und nach dem Test: Kamera wirbt normal (−44 dBm, öffentliche Adresse,
  altes Werbe-Format, verbindbar). Werbe-Paket: `02 01 06`, Dienst `F0 FF`, Abschnitt `12`,
  Hersteller `AA 08 1A 00 FA …`. Der Name «OSMO360» steht nur in der Scan-Antwort.
- Die Uhr sah in 75 Sekunden 6 andere Geräte, die Kamera nicht. Kein Absturz.
- **Vermutung:** Im ersten Test hat die Uhr die Kamera gekoppelt (Abfrage «Unknown Ble …
  offene Verbindung»). Gekoppelte Geräte liefert die Uhr im Scan nicht mehr.
- Neu: Vor dem Scan fragt das Feld die Liste der gekoppelten Geräte ab (`getBondedDevices`,
  wie die Referenz) und verbindet direkt. Ein gekoppeltes Gerät ohne Namen und Daten wird
  probiert; ob es die Kamera ist, zeigt der Dienst FFF0 nach dem Verbinden. Schlägt der
  Versuch fehl, löst das Feld die Kopplung wieder. In der Anzeige steht «K1» für 1 gekoppeltes Gerät.

## Was das Datenfeld tun soll (noch ungetestet)

- Sucht die Kamera, verbindet und meldet sich an. Bei der ersten Kopplung zeigt die
  Kamera einen Code. Im Feld steht «An Kamera OK 17s» (Countdown) und «Code 1234»:
  an der Kamera innert 20 Sekunden bestätigen. Sonst lehnt die Kamera ab, und das
  Feld versucht es nach 10 Sekunden von selbst wieder.
- Startet die Aufnahme, wenn die Aktivität startet. Stoppt sie bei «Stopp».
  Bei Auto-Pause läuft die Aufnahme weiter.
- Sendet jede Sekunde ein GPS-Paket, wenn GPS gültig ist.
- Anzeige: Zeile 1 Zustand oder «● REC mm:ss», Zeile 2 «Akku xx %».
- Rotes Feld «KEINE AUFNAHME» mit Vibration/Ton, wenn die Aktivität länger als
  10 Sekunden läuft und die Kamera nicht aufnimmt.

Hintergründe, Entscheidungen und Risiken: `docs/garmin-notizen.md`.

## Vierter Test (Durchbruch) und Aufnahme-Modi

**Was im Log stand (Fenix 8, nach Neustart von Uhr und Kamera):**

- `Gekoppelte Geraete: 0` – die Kamera war **nicht** gekoppelt (K0). Sie wurde ganz
  normal im Scan gefunden (Grund «Hersteller», Signal −54), danach verbunden,
  angemeldet und die Aufnahme gestartet.
- Anders als bei den Tests davor war nur der Neustart von Uhr und Kamera.
  Welcher der beiden Neustarts geholfen hat, ist **nicht bekannt**.
- Absturz: In `CIQ_LOG.YML` steht kein Eintrag zu OsmoLink (nur ein alter Fehler
  von «UV Index»). Das Feld wurde aber 4 s nach dem ersten Verbindungsversuch neu
  geladen. Ob das ein Absturz oder ein normales Neuladen war, zeigt das Log nicht.
  Neu schreibt das Feld beim Beenden «Stopp (Datenfeld beendet)» ins Log: Fehlt
  diese Zeile vor einem neuen «Start», war es ein Absturz.

**Aufnahme-Modi** (Verbinden geschieht immer automatisch):

| Modus | Verhalten |
|---|---|
| Nur verbinden (GPS) – Standard | Aufnahme an der Kamera selbst starten. |
| Mit Aktivität | Aufnahme läuft mit der Aktivität. Nur hier gibt es die Warnung «KEINE AUFNAHME». |
| Automatisch nach Tempo | Start ab 8 km/h, Stopp nach 60 s unter 3 km/h (beides einstellbar). |

In jedem Modus: GPS wird gesendet, sobald die Kamera verbunden ist. Start und Stopp der Aufnahme vibrieren kurz
(Edge: Ton). Die Warnung «KAMERA WEG» kommt, wenn die Verbindung während der
Aktivität länger als 10 s fehlt.

**Antippen geht nicht:** Ein Datenfeld bekommt von Garmin keine Tasten und kein
Antippen (in der SDK-Doku zu `WatchUi.DataField` gibt es nichts dazu). Darum gibt
es keinen Modus «Antippen». Die Runden-Taste wurde verworfen, weil sie Runden in
der Aktivität erzeugt.

**Einstellung finden:** Auf dem Gerät bei den Connect-IQ-Feldern (Einstellungen des
Felds «OsmoLink»). Ein Druck auf eine Zeile schaltet zum nächsten Wert. Der genaue
Menüweg auf der Fenix 8 ist **nicht geprüft**. In der Connect-IQ-App am Handy
erscheinen Einstellungen nur für Felder aus dem Store, nicht für eine von Hand
kopierte Datei (Annahme, nicht geprüft).

**Anzeige:** Kleines Feld (Fenix 8 immer, Edge ab ca. 3 Feldern): Zustand und Akku.
Grosses Feld (Breite und Höhe ab 300 Punkten): dazu Restzeit Speicher, «GPS an
Kamera» mit Haken oder Kreuz und der Modus. Bilder aus dem Simulator:
`docs/garmin-fenix-1feld.png`, `-2felder.png`, `docs/garmin-edge-1feld.png`,
`-2felder.png`, `-4felder.png`. Die roten Warn-Anzeigen sind im Simulator nicht
geprüft.

**GPS prüfen:** Im Log steht alle 30 s eine Zeile `GPS gueltig=… guete=… gesendet=…`
mit Position, Tempo, Höhe und dem Paket als Hex (lesbar mit `gps_lesen` in
`tools/dji_protocol.py`). Lücken über 10 s werden gemeldet. «GPS an Kamera ✓» heisst
nur: Die Uhr sendet. Die Status-Meldung der Kamera hat laut Doku **kein** Feld, das
den GPS-Empfang bestätigt. Das Abspielen einer Fahrt im Simulator
(Simulation → Activity Data) liess sich nicht automatisch starten und ist offen.

### Anmeldung ohne Code und Ende der Aktivität (19.12.2026, nach Test 4)

**Beobachtung:** Die Kamera verlangte bei jeder Verbindung mit der Fenix 8 den Code.

**Was vorher war:** Die Uhr sendete immer `verify_mode = 1` und dieselbe Kennung wie
das PC-Skript und die DJI-Demo (`0x12345678`, `38:34:56:78:9A:BC`). Die Kennung war
also schon bei jedem Start gleich. Warum die Kamera trotzdem den Code verlangte, ist
**nicht bekannt**.

**Neu:**
- Die Uhr erzeugt einmal eine eigene Kennung (device_id und Adresse) und speichert
  sie (`Application.Storage`, Schlüssel `gid`, `mac`). Sie bleibt bei jedem Start gleich.
  **Annahme:** Die Kamera nimmt jede device_id an (bisher nur `0x12345678` getestet).
- Allererste Kopplung: `verify_mode = 1` (Code). Hat die Kamera einmal angenommen
  (Schlüssel `gekoppelt`), kommt zuerst immer `verify_mode = 0`. Lehnt die Kamera das
  ab, folgt sofort ein Versuch mit `verify_mode = 1`.
- Im Log: «Anmeldung gesendet: verify_mode …», «Kamera nimmt an: verify_mode …, nach
  … s, ohne Code» oder «Kamera lehnt ab: …». Ob die Kamera den Code gezeigt hat,
  meldet sie nicht. Das Log schliesst es aus der Zeit (unter 8 s = ohne Code).
- Wegen der neuen Kennung fragt die Kamera beim nächsten Verbinden **einmal** nach
  dem Code.
- Wird das Feld auf der Uhr gelöscht und neu installiert, kann der Speicher weg sein
  (nicht geprüft). Dann gibt es eine neue Kennung und einmal den Code.

**Aufnahme endet nicht mehr mit der Aktivität:**
- Pause (Timer gestoppt oder Auto-Pause): Die Aufnahme läuft in allen Modi weiter.
  Im Modus «Automatisch nach Tempo» ruht die Rechnung während der Pause.
- «Nur verbinden»: Das Feld sendet nie Start oder Stopp.
- Neue Einstellung «Stopp bei Ende» (Ja/Nein, Standard Nein) für die anderen zwei
  Modi. Ende heisst Speichern oder Verwerfen, nicht Pause.
- Läuft die Aufnahme beim Ende weiter: Hinweis «Aufnahme läuft weiter / ohne GPS»
  (15 s) und Vibration. **Nicht geprüft:** ob die Uhr das Feld nach dem Speichern
  noch lange genug zeigt.

Geprüft: 7 Tests im Simulator, Bau für beide Geräte. Anmeldung und Ende der
Aktivität sind **nicht** mit Kamera und Uhr geprüft.

### Fünfter Test: kein GPS im Mimo-Dashboard (19.12.2026)

**Beobachtung:** GPS auf der Uhr bereit, Aufnahme lief, im Dashboard keine Daten.
Mit «Datenimport → Garmin Connect» erschienen die Daten.

**Log (Build `0ba7c0c`):** Über 4 Minuten stand alle 30 s
`GPS gueltig=nein guete=4 gesendet=0 Kamera=verbunden`. Die Uhr hatte also guten
GPS-Empfang, hat aber **kein einziges GPS-Paket** gesendet.

**Ursache:** Im Manifest fehlte die Berechtigung `Positioning`. Laut SDK-Doku ist
`Activity.Info.currentLocation` ohne sie immer leer. Die Güte (`guete`) kommt
trotzdem an, darum sah alles gut aus.

**Behoben:** Berechtigung `Positioning` im Manifest.

**Dazu:**
- Schreibfehler werden gezählt und stehen im Log (`schreibfehler=…` in der
  GPS-Zeile, die ersten 10 einzeln). Vorher wurden sie nicht protokolliert, für
  diesen Test gibt es dazu also keine Aussage.
- Neuer Test `testGpsWiePcSkript`: Die 48 Bytes GPS-Nutzdaten der Uhr sind Byte für
  Byte gleich wie die von `tools/dji_protocol.py` (gleiche Eingaben). Ein echtes
  Paket von der Uhr gab es im Log nicht zum Vergleichen.
- Die 20-Byte-Stücke: Das nächste Stück geht erst nach dem Rückruf des vorherigen
  hinaus (`pumpen` / `beiGeschrieben`). Anmeldung (51 Bytes, 3 Stücke) und
  Aufnahme-Befehl kamen in diesem Test bei der Kamera an.

**Weitere Befunde im Log:**
- Erste Anmeldung nach 23 s abgelehnt, zweite nach 6 s angenommen.
- Bei 1871 s sendete die alte Version «Aufnahme Stopp» (Stopp der Aktivität). Das
  ist mit der neuen Regel (Aufnahme endet nicht mit der Aktivität) behoben.

**Nicht geprüft:** GPS mit der neuen Version auf der Uhr und im Dashboard. Der
Simulator lieferte ohne abgespielte Fahrt keine Position.

### Edge 1050: erste Installation (19.12.2026)

- Stand `efec981` für `edge1050` gebaut, 8 Tests im Simulator (Gerät edge1050) bestanden.
- `OSMOLINK.PRG` per USB (MTP) nach `Garmin\Apps` kopiert, zurückgelesen und mit dem
  Bau verglichen (gleiche Prüfsumme).
- Leere `OSMOLINK.TXT` in `Garmin\Apps\LOGS` angelegt (0 Bytes).
- Der Edge zeigt die Datei-Zeiten eine Stunde früher als der PC.
- **Nicht geprüft:** das Feld auf dem echten Edge (Anzeige, Verbinden, Einstellungen,
  Log). Der Edge hat seine eigene Kennung, die Kamera fragt beim ersten Mal nach dem Code.

### Edge 1050, erster Test: «Fehler: Verbindung» (19.12.2026)

**Log (Build `d9bbd69`):**
- Die Kamera wird jedes Mal gefunden (Grund «Hersteller», Signal −34 bis −94).
- 7 Versuche: `Verbinde (pairDevice), Geraet da`, danach kommt **kein**
  Verbindungs-Rückruf. Nach 20 s bricht das Feld ab («Fehler: Verbindung»).
- Auf der Fenix 8 kam der Rückruf mit demselben Code nach 3–5 s.
- `Gekoppelte Geraete: 0`, kein Absturz, kein Eintrag in CIQ_LOG (Datei fehlt).
- **Ursache nicht bekannt.** Unser Ablauf ist derselbe wie im Garmin-Beispiel
  (NordicThingy52CoinCollector: Scan aus, dann `pairDevice`).

**GPS auf dem Edge geht:** `GPS gueltig=ja guete=4`, das Paket im Log ergibt mit
`gps_lesen` Position 47.xxxxx / 8.xxxxx, Zeit 25:33:53 (= 17:33:53 UTC + 8).
Die Berechtigung `Positioning` wirkt also. Gesendet wurde nichts, weil keine Kamera
verbunden war.

**Neu (Versuch, keine gesicherte Korrektur):** Das Feld wechselt nach jedem
Fehlschlag den Weg und merkt sich den, der funktioniert (`Storage`, Schlüssel `weg`):
A = Scan aus, 20 s warten (wie bisher). B = Scan aus, 60 s warten. C = Scan bleibt
an, 30 s warten. Im Log: «Verbinde (pairDevice), Weg …», «Verbunden nach … s mit
Weg …» oder «Kein Verbindungs-Rueckruf nach … s mit Weg …, isConnected …».

### Edge 1050, zweiter Test und Forumsberichte (19.12.2026)

**Gerät:** Edge 1050, Teilenummer 006-B4440-00, `SoftwareVersion` 3322 (aus
`GarminDevice.xml`; **Annahme:** entspricht Firmware 33.22).

**Log (Build `ac456d2`, nach Neustart von Edge und Kamera):**
- Weg A: kein Rückruf nach 20 s, `isConnected nein`.
- Weg B: kein Rückruf nach 60 s, `isConnected nein`.
- Weg C wurde nicht mehr probiert (Aktivität nach ca. 2 Minuten beendet).
- Kamera wurde jedes Mal gefunden. Kein Code an der Kamera (Angabe des Nutzers).

**Garmin-Forum (gelesen 19.12.2026):**
- Fehlerbericht CIQQA-4711 «pairDevice() never connects to an unencrypted BLE
  peripheral» (8.9.2026, Status «Acknowledged», keine Antwort von Garmin, keine
  Firmware mit Korrektur genannt). Gemeldet für Fenix 7 Pro, Fenix 8 AMOLED 47 mm
  (Firmware 24.20) und Instinct 3 Solar – dort ausdrücklich mit einer **DJI Osmo 360 II**.
  Ohne Wirkung laut den Meldern: `SECURE_PAIR_BOND`, Wartezeiten bis 60 s, Neustart von
  Uhr und Kamera, Handy-Verbindung an/aus, ältere SDK. Kein bestätigter Ausweg.
- Thema 443722: Edge 840 (Firmware 31.33), Datenfeld, gleiche Erscheinung mit einer
  Kamera, Abfrage «offene Verbindung» wurde bestätigt. Keine Lösung.
- Der Edge 1050 wird in keinem der Berichte genannt.
- https://forums.garmin.com/developer/connect-iq/i/bug-reports/pairdevice-never-connects-to-an-unencrypted-ble-peripheral----no-callback-no-exception-just-times-out
- https://forums.garmin.com/developer/connect-iq/f/discussion/443722/bledelegate-after-pairdevice-returns-a-valid-device-no-onconnectedstatechanged-is-called-back

**Einordnung:** Die Erscheinung auf dem Edge ist dieselbe wie im Fehlerbericht. Auf
unserer Fenix 8 Solar 51 mm (Firmware 24.25) klappt die Verbindung dagegen seit dem
Neustart (Tests 4 und 5), davor nicht. Warum, ist **nicht bekannt**.

### Edge 1050: Testversion mit Kopplung (19.12.2026)

- Neuer Weg D, **nur auf dem Edge 1050** (Teilenummer 006-B4440-00): wie A, aber mit
  `setConnectionStrategy(CONNECTION_STRATEGY_SECURE_PAIR_BOND)`, 40 s warten. Vom
  Nutzer als Test erlaubt. Die anderen Wege setzen wieder `CONNECTION_STRATEGY_DEFAULT`.
- Reihenfolge auf dem Edge: C, D, A, B (A und B sind dort schon ohne Erfolg getestet).
  Ein ganzer Durchgang dauert gut 3 Minuten. Fenix 8: unverändert A, B, C.
- Verbindungs-Limit: Das Log zeigt jetzt `freie Verbindungen` (`getAvailableConnectionCount`)
  vor jedem Versuch und nach jedem Fehlschlag. Im Forum hatten die Betroffenen freie
  Plätze (Edge 840: 6, Instinct 3: 5). Ob das Limit beim Edge 1050 eine Rolle spielt,
  zeigt erst das Log.
- Neu im Log: «Verschluesselungs-Rueckruf, Status …» (`onEncryptionStatus`).
- Geprüft: 8 Tests, Bau für beide Geräte, Datei auf dem Edge zurückgelesen. Weg D ist
  **nicht** getestet (der Simulator hat kein Bluetooth-Gerät).

### Edge 1050, dritter Test: alle vier Wege ohne Erfolg (19.12.2026)

**Log (Build `db8100b`, `SoftwareVersion` weiterhin 3322):**

| Weg | Wartezeit | Ergebnis |
|---|---|---|
| C (Scan bleibt an) | 30 s | kein Rückruf, 2 Versuche |
| D (Kopplung, `SECURE_PAIR_BOND`) | 40 s | kein Rückruf, 2 Versuche, kein Verschlüsselungs-Rückruf |
| A | 20 s | kein Rückruf |
| B | 60 s | kein Rückruf |

- `Gekoppelte Geraete: 0`, `isConnected nein` bei jedem Versuch.
- **Freie Verbindungen:** vor jedem Versuch 6. Nach dem Fehlschlag meist 5 (einmal 6),
  nach dem Lösen wieder 6. Das Limit ist also **nicht** die Ursache. Der Edge belegt
  während des Versuchs einen Platz, meldet die Verbindung aber nie. Dasselbe beschreibt
  der Melder mit Instinct 3 und Osmo 360 II im Fehlerbericht CIQQA-4711.
- Kamera wurde jedes Mal gefunden. Keine Abfrage am Edge, kein Code an der Kamera
  (Angabe des Nutzers).

**Stand:** Auf dem Edge 1050 (3322) verbindet sich das Datenfeld nicht mit der Kamera.
Alle Wege, die Connect IQ bietet, sind probiert. Eine Lösung von unserer Seite ist
nicht bekannt.

### Edge 1050, vierter Test: ohne «OsmoTrack REC», nach Neustart (19.12.2026)

Vorher hat der Nutzer die App «OsmoTrack REC» vom Edge gelöscht und den Edge neu
gestartet. Build `db8100b`, `SoftwareVersion` 3322.

**Log:**
- Zwei kurze Läufe (41–96 s nach dem Einschalten): Scan lief, in 30 s 214 Ergebnisse
  von 7 Geräten, **die Kamera war nicht dabei**. Ob sie da eingeschaltet war, steht
  nicht im Log.
- Nach einem weiteren Neustart: Kamera gefunden, Weg C begonnen, nach 9 s wurde das
  Feld neu geladen. Beim Neuladen waren kurz nur 5 Verbindungen frei (der Platz vom
  abgebrochenen Versuch), danach wieder 6.
- Weg C: kein Rückruf nach 30 s. Weg D (Kopplung): kein Rückruf nach 40 s.
  `isConnected nein`, `Gekoppelte Geraete: 0`.
- GPS war gültig (Güte 4), gesendet 0, weil keine Kamera verbunden war.

**Ergebnis:** Das Löschen von «OsmoTrack REC» und der Neustart haben nichts geändert.
Stand wie beim dritten Test: Auf dem Edge 1050 (3322) kommt keine Verbindung zustande.

**Dateien von OsmoLink auf dem Edge** (der Edge verschiebt die PRG selbst):
`Garmin\Apps\Media\OSMOLINK.PRG`, `Garmin\Apps\SETTINGS\OSMOLINK.SET`,
`Garmin\Apps\DATA\MEDIA\OBJSTORE\OSMOLINK\OSMOLINK.SEN`, `Garmin\Apps\LOGS\OSMOLINK.TXT`.
Der Nutzer löscht sie selbst.

