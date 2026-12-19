# OsmoLink

Garmin-Connect-IQ-App, die eine **DJI Osmo 360 II** per Bluetooth LE von
**Garmin Fenix 8** und **Edge 1050** aus steuert und Sport-/GPS-Daten an die
Kamera sendet.

Status (19.12.2026): **Phase 2**. Das Protokoll ist an der echten Kamera getestet
(PC-Skript in `tools/`). Das Garmin-Datenfeld in `garmin/` ist geschrieben, aber noch
**nicht gebaut**: Das Connect IQ SDK fehlt (Anmeldung bei Garmin nötig, siehe
`garmin/README.md`).

Dazu gehört die Android-App «OsmoLink Phone» (eigenes Repository `osmolink-phone`).

## Ordner

| Ordner    | Inhalt                                              |
|-----------|-----------------------------------------------------|
| `docs/`   | `protokoll-zusammenfassung.md`, `garmin-notizen.md` |
| `tools/`  | Python-Skripte (Mitschnitt auswerten, PC-Testskript) |
| `garmin/` | Connect-IQ-App (Monkey C)                           |

## Phasen

1. Mitschnitte und Analyse
2. Protokoll entschlüsseln, Testskript am PC
3. Connect-IQ-App (Datenfeld)
4. Test und Feinschliff

Am Ende jeder Phase gibt es einen Git-Tag (z. B. `phase-1-doku`, `phase-2-prototyp`).

## Was nicht ins Repository gehört

Mitschnitte (btsnoop/pcap), Videos, Schlüssel und Build-Ordner sind über
`.gitignore` ausgeschlossen. Der Garmin-Schlüssel liegt ausserhalb des Repositorys
in `C:\Users\<Name>\.osmolink\`. Mitschnitte enthalten
Geräteadressen und bleiben nur lokal.
