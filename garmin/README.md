# garmin – Connect-IQ-Datenfeld «OsmoLink»

**Stand 19.12.2026: Der Code ist geschrieben, aber noch NICHT gebaut und NICHT getestet.**
Grund: Das Connect IQ SDK fehlt auf dem PC. Die Geräte-Dateien (Fenix 8, Edge 1050)
gibt Garmin nur nach Anmeldung mit einem Garmin-Konto heraus. Das musst du selbst tun
(Schritte unten, ca. 10 Minuten).

| Ordner / Datei | Inhalt |
|---|---|
| `shared/source/DjiProtokoll.mc` | Paketaufbau und Prüfsummen (aus `tools/dji_protocol.py` übertragen) |
| `shared/source/Kamera.mc` | Bluetooth: suchen, verbinden, anmelden, Warteschlange, Aufnahme, Status |
| `datenfeld/source/OsmoLinkApp.mc` | Einstieg des Datenfelds |
| `datenfeld/source/OsmoFeld.mc` | Anzeige, GPS-Paket, Start/Stopp mit der Aktivität, Warnung |
| `datenfeld/source/DjiTest.mc` | Tests mit den Paketen aus der DJI-Demo (laufen im Simulator) |
| `datenfeld/manifest.xml` | Geräte-Liste und Berechtigung Bluetooth |
| `bauen.bat` | Baut das Datenfeld für ein Gerät (noch nicht ausprobiert) |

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

## Einmalig: Connect IQ SDK installieren (das musst du selbst tun)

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

## Bauen (erst nach der Installation)

```
garmin\bauen.bat fenix847mm
garmin\bauen.bat edge1050
```

Ergebnis: `garmin\bin\<Gerät>\OSMOLINK.PRG`. Die Geräte-IDs stehen in
`datenfeld/manifest.xml`. Sie sind noch **nicht** gegen das SDK geprüft
(`edge1050` ist eine Annahme).

## Auf das Gerät bringen (erst wenn es baut)

1. Uhr oder Edge per USB anschliessen.
2. `OSMOLINK.PRG` in den Ordner `GARMIN\APPS` des Geräts kopieren. Den Namen nicht
   ändern: Bei längeren Namen löscht das Gerät die Datei ohne Meldung.
3. Gerät sicher auswerfen, Kabel abziehen.
4. In einem Aktivitätsprofil (z. B. Rad) eine Datenseite bearbeiten und unter
   «Connect IQ» das Feld «OsmoLink» wählen. Am besten ein grosses Feld (1 oder 2 Felder pro Seite).

Stürzt das Feld ab, steht der Grund in der Datei `GARMIN\APPS\LOGS\CIQ_LOG.YML`
auf dem Gerät (**Annahme** zum genauen Ordner, laut Referenz heisst die Datei so).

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
