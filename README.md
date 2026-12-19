# OsmoLink

Garmin-Connect-IQ-App, die eine **DJI Osmo 360 II** per Bluetooth LE von
**Garmin Fenix 8** und **Edge 1050** aus steuert und Sport-/GPS-Daten an die
Kamera sendet.

Status: **Phase 1 – Analyse** (noch kein lauffähiger Code)

## Ordner

| Ordner    | Inhalt                                              |
|-----------|-----------------------------------------------------|
| `docs/`   | PROTOKOLL.md, Anleitungen                           |
| `tools/`  | Python-Skripte (Mitschnitt auswerten, PC-Testskript) |
| `garmin/` | Connect-IQ-App (Monkey C)                           |

## Phasen

1. Mitschnitte und Analyse
2. Protokoll entschlüsseln, Testskript am PC
3. Connect-IQ-App (Datenfeld)
4. Test und Feinschliff

Am Ende jeder Phase gibt es einen Git-Tag (z. B. `phase-1-fertig`).

## Was nicht ins Repository gehört

Mitschnitte (btsnoop/pcap), Videos, Schlüssel (`developer_key`) und
Build-Ordner sind über `.gitignore` ausgeschlossen. Mitschnitte enthalten
Geräteadressen und bleiben nur lokal.
