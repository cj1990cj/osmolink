# tools – PC-Testskript für die Kamera

| Datei | Zweck |
|---|---|
| `osmo_test.py` | Testskript mit Menü: scannen, verbinden, Aufnahme, GPS senden |
| `dji_protocol.py` | Paketaufbau und Prüfsummen (wird später nach Monkey C übertragen) |
| `test_dji_protocol.py` | Tests: vergleicht unsere Pakete mit echten Paketen aus der DJI-Demo |
| `requirements.txt` | Liste der nötigen Python-Bibliotheken (nur «bleak») |

## Einmalig: Installation

1. Im Windows-Explorer den Ordner `Garmin\tools` öffnen.
2. Oben in die Adresszeile klicken, `powershell` eintippen, Enter drücken.
   Es öffnet sich ein blaues/schwarzes Fenster.
3. Diesen Befehl eintippen und Enter drücken:

   ```
   python -m pip install -r requirements.txt
   ```

   Am Ende sollte «Successfully installed bleak ...» stehen.

## Vor jedem Test

- Kamera einschalten und neben den PC legen.
- Bluetooth am PC einschalten.
- **Mimo-App am Handy ganz schliessen** (oder Bluetooth am Handy ausschalten).
  Die Kamera kann sonst besetzt sein.
- Die GPS-Fernsteuerung ausschalten.
- Die Kamera **nicht** in den Windows-Bluetooth-Einstellungen koppeln. Das Skript verbindet selbst.

## Start

Im PowerShell-Fenster (Ordner `tools`):

```
python osmo_test.py
```

Es erscheint ein Menü. Zahl eintippen, Enter drücken.

## Reihenfolge für den ersten Test

1. **`1` Scannen** – Die Kamera sollte in der Liste erscheinen.
2. **`2` Verbinden** – Auf die Kamera schauen. Zeigt sie ein Fenster mit einem Code,
   muss er gleich sein wie im PC-Fenster. An der Kamera bestätigen.
   Ziel: «Anmeldung erfolgreich».
3. **`3` Aufnahme starten** – Nimmt die Kamera auf?
4. **`5` GPS-Test** – läuft 60 Sekunden, während die Kamera aufnimmt.
5. **`4` Aufnahme stoppen**
6. **`6` Trennen**, dann **`0` Beenden**.
7. In Mimo das Video öffnen: Gibt es ein Dashboard und eine Karte
   (kurze Strecke in Zürich Richtung Norden, ca. 15 km/h, 410 m)?

Falls `3`/`4` nicht wirken: **`7` Aufnahmetaste** probieren (anderer Weg für Start/Stopp).

### Zweiter Durchgang: Garmin-Test

Garmin-Geräte können vermutlich nur kleine Stücke von 20 Bytes senden.
Mit **`8`** schaltet das Skript auf solche Stücke um. Danach alles nochmals testen
(trennen, neu verbinden, Aufnahme, GPS). Dieser Test zeigt, ob die Kamera das annimmt.

## Logdatei

Jeder Start schreibt eine Datei in den Ordner `Garmin\mitschnitte`
(z. B. `osmo_test_20261219_101500.log`) mit allen Paketen und Zeitstempeln.
Die Datei enthält die Bluetooth-Adresse der Kamera und wird **nicht** auf GitHub hochgeladen.

In der Konsole erscheint die Status-Meldung der Kamera nur, wenn sich etwas ändert
(sie kommt sonst 2 Mal pro Sekunde). In der Logdatei steht jede Meldung.

## Tests ohne Kamera

```
python -m unittest test_dji_protocol -v
```

Alle Tests müssen «ok» zeigen. Sie prüfen Prüfsummen und Paketaufbau gegen
Beispielpakete aus der DJI-Demo.

## Häufige Fehler

| Meldung | Was tun |
|---|---|
| «Die Bibliothek bleak fehlt» | Installation oben ausführen |
| «Keine DJI-Kamera gefunden» | Kamera an? Nahe am PC? Mimo geschlossen? An der Kamera: Einstellungen → Drahtlose Verbindung einschalten, evtl. «Verbindung zurücksetzen» |
| «Die Kamera hat sich nicht gemeldet (30 s)» | Fenster an der Kamera bestätigen. Sonst Logdatei an Claude geben |
| «FEHLER (Windows-Bluetooth)» | Bluetooth am PC aus- und wieder einschalten |
