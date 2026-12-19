# garmin – Connect-IQ-Datenfeld «OsmoLink»

**Stand 19.12.2026: Der Code ist geschrieben, aber noch NICHT gebaut und NICHT getestet.**
Auf dem PC fehlt das Connect IQ SDK. Zuerst die Installation unten machen.

| Ordner / Datei | Inhalt |
|---|---|
| `shared/source/DjiProtokoll.mc` | Paketaufbau und Prüfsummen (aus `tools/dji_protocol.py` übertragen) |
| `shared/source/Kamera.mc` | Bluetooth: suchen, verbinden, anmelden, Warteschlange, Aufnahme, Status |
| `datenfeld/source/OsmoLinkApp.mc` | Einstieg des Datenfelds |
| `datenfeld/source/OsmoFeld.mc` | Anzeige, GPS-Paket, Start/Stopp mit der Aktivität, Warnung |
| `datenfeld/source/DjiTest.mc` | Tests mit den Paketen aus der DJI-Demo (laufen im Simulator) |
| `datenfeld/manifest.xml` | Geräte-Liste und Berechtigung Bluetooth |
| `developer_key.der` | Dein Schlüssel zum Signieren. **Nur lokal, wird nie hochgeladen.** |

Der Ordner `shared` ist vom Datenfeld getrennt. Eine spätere eigene Geräte-App
(Fernbedienung ohne Aktivität) kann ihn unverändert mitbenutzen.

## Schlüssel sichern

`garmin/developer_key.der` und `developer_key.pem` wurden am 19.12.2026 neu erzeugt.
Bitte beide an einen sicheren Ort kopieren (z. B. USB-Stick). Geht der Schlüssel
verloren, kann eine spätere Version die installierte App nicht mehr ersetzen.

## Einmalig: Connect IQ SDK installieren

Dafür brauchst du ein Garmin-Konto (dasselbe wie für Garmin Connect geht).

1. Im Browser öffnen: https://developer.garmin.com/connect-iq/sdk/
2. «Accept & Download» für **Windows** wählen. Es lädt den «SDK Manager» als ZIP-Datei.
3. Die ZIP-Datei entpacken (z. B. nach `C:\Garmin\sdkmanager`) und `sdkmanager.exe` starten.
4. Mit dem Garmin-Konto anmelden.
5. Reiter **SDK**: bei der neuesten Version (oberste Zeile) auf das Download-Symbol klicken
   und danach «Set as current SDK» wählen.
6. Reiter **Devices**: nach `fenix 8` suchen und **alle** fēnix-8-Einträge herunterladen.
   Dann nach `Edge 1050` suchen und herunterladen.
7. SDK Manager schliessen und Claude sagen: «SDK ist installiert».

Claude liest danach die genauen Geräte-IDs und das Speicherlimit aus dem SDK,
baut die App für beide Geräte und ergänzt diese Anleitung (Kopieren auf Uhr und
Edge, Datenfeld hinzufügen, erster Test, Fehlerprotokolle).

Nicht nötig, aber praktisch: In Visual Studio Code die Erweiterung «Monkey C» von
Garmin installieren. Damit lässt sich der Simulator starten.

## Was das Datenfeld tun soll (noch ungetestet)

- Sucht die Kamera, verbindet und meldet sich an. Zeigt die Kamera einen Code, steht
  derselbe Code im Feld: an der Kamera bestätigen.
- Startet die Aufnahme, wenn die Aktivität startet. Stoppt sie bei «Stopp».
  Bei Pause läuft die Aufnahme weiter.
- Sendet jede Sekunde ein GPS-Paket, wenn GPS gültig ist.
- Anzeige: Zeile 1 Zustand oder «● REC mm:ss», Zeile 2 «Akku xx %».
- Rotes Feld «KEINE AUFNAHME» mit Vibration/Ton, wenn die Aktivität länger als
  10 Sekunden läuft und die Kamera nicht aufnimmt.
