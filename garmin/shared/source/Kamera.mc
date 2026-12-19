// ============================================================================
// Kamera.mc – Bluetooth-Verbindung zur DJI-Kamera (gemeinsamer Teil).
//
// Diese Klasse kennt weder Datenfeld noch Aktivität. Sie kann darum später
// auch von einer eigenen Geräte-App (Fernbedienung) benutzt werden.
// Der Besitzer muss nur:
//   - einmal start() aufrufen,
//   - etwa 1 Mal pro Sekunde tick() aufrufen (Datenfeld: aus compute()),
//   - mit setzeSoll(true/false) sagen, ob die Kamera aufnehmen soll,
//   - bei Bedarf sendeGps(nutzdaten) aufrufen.
// Eine Fernbedienungs-App ruft tick() aus einem Timer auf und setzeSoll()
// aus dem Tastendruck. Anzeige-Werte: mZustand, mCode, anmeldeRestSekunden(),
// nimmtAuf(), aufnahmeSekunden(), mAkku, mRecFehler, mFehlerText.
//
// Ablauf: Profil anmelden -> scannen -> verbinden -> Notify einschalten ->
//         Anmeldung (0x0019) -> bereit.
// Lösungswege (Warteschlange, 20-Byte-Stücke, Scan) nach dem MIT-Projekt
// github.com/H8361/garmin_connect_dji, siehe docs/garmin-notizen.md.
// ============================================================================

import Toybox.Application;
import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Time;

// Zustände der Verbindung
const Z_AUS = 0;          // noch nicht gestartet
const Z_SUCHE = 1;        // sucht die Kamera
const Z_VERBINDE = 2;     // Bluetooth-Verbindung wird aufgebaut
const Z_ANMELDUNG = 3;    // wartet auf Bestätigung der Kamera (evtl. Code)
const Z_BEREIT = 4;       // angemeldet, Befehle möglich
const Z_FEHLER = 5;       // Fehler, neuer Versuch folgt automatisch

const STUECK = 20;                    // höchstens 20 Bytes pro Schreibvorgang (Garmin-Grenze)
const DJI_HERSTELLER = 0x08AA;        // Hersteller-Nummer von DJI im Werbe-Paket

// Status-Abfrage: zuerst sparsam (Kamera meldet nur auf Anfrage, alle
// STATUS_ABSTAND_MS). Annahme: push_mode 1 «einmal» funktioniert (nicht
// getestet). Kommt so nichts, wird auf push_mode 3 (2 Mal pro Sekunde,
// am PC getestet) umgeschaltet.
const STATUS_ABSTAND_MS = 5000;
const STATUS_FRISCH_MS = 15000;       // so lange gilt eine Status-Meldung als aktuell

// Die Kamera wartet ca. 20 s auf die Bestätigung des Codes und lehnt dann
// selbst ab (Kameratest 19.12.2026). Für den Countdown in der Anzeige.
const ANMELDE_FENSTER_MS = 20000;

// Nimmt die Bluetooth-Rückrufe von Garmin entgegen und reicht sie weiter.
class KameraDelegate extends BluetoothLowEnergy.BleDelegate {

    var mKamera;

    function initialize(kamera) {
        BleDelegate.initialize();
        mKamera = kamera;
    }

    function onProfileRegister(uuid, status) {
        mKamera.beiProfil(status);
    }

    function onScanStateChange(zustand, status) {
        mKamera.beiScanZustand(zustand, status);
    }

    function onScanResults(ergebnisse) {
        mKamera.beiScan(ergebnisse);
    }

    function onEncryptionStatus(geraet, status) {
        mKamera.log("Verschluesselungs-Rueckruf, Status " + status);
    }

    function onConnectedStateChanged(geraet, zustand) {
        mKamera.beiVerbindung(geraet, zustand);
    }

    function onCharacteristicChanged(merkmal, wert) {
        mKamera.beiMeldung(wert);
    }

    function onCharacteristicWrite(merkmal, status) {
        if (status != BluetoothLowEnergy.STATUS_SUCCESS) {
            mKamera.schreibFehler("Rueckruf Status " + status);
        }
        mKamera.beiGeschrieben();
    }

    function onDescriptorWrite(descriptor, status) {
        mKamera.log("Notify eingeschaltet, Status " + status);
        mKamera.beiGeschrieben();
    }
}

class Kamera {

    // ---- Zustand, den die Anzeige lesen darf ----
    var mZustand = Z_AUS;
    var mCode = 0;                 // Code, den die Kamera evtl. anzeigt
    var mFehlerText = "";
    var mAkku = null;              // Akku der Kamera in %, null = unbekannt
    var mRestSek = null;           // restliche Aufnahmezeit laut Kamera in Sekunden, null = unbekannt
    var mAnmeldeStart = 0;         // Beginn der Anmeldung (System.getTimer)

    // ---- Eigene Kennung und Kopplung (bleiben im Speicher der Uhr) ----
    hidden var mGeraeteId = null;  // device_id in der Anmeldung
    hidden var mAdresse = null;    // mac_addr in der Anmeldung, 6 Bytes
    hidden var mGekoppelt = false; // die Kamera hat uns schon einmal angenommen
    hidden var mModus1 = false;    // nächste Anmeldung mit verify_mode 1 (nach Ablehnung)
    hidden var mAnmeldeModus = 0;  // verify_mode der laufenden Anmeldung
    var mRecFehler = false;        // Start/Stopp wurde mehrmals nicht bestätigt

    // ---- Bluetooth ----
    hidden var mUuidDienst;
    hidden var mUuidNotify;
    hidden var mUuidWrite;
    hidden var mGeraet = null;
    hidden var mSchreib = null;    // Characteristic FFF5
    hidden var mScanAktiv = false;
    hidden var mWarteBis = 0;      // frühester Zeitpunkt für den nächsten Scan
    hidden var mFrist = 0;         // Zeitlimit für Verbinden / Anmeldung

    // ---- Fehlersuche: Zähler für die Anzeige und das Log ----
    hidden var mProfilOk = false;      // Rückruf «Profil angemeldet» ist gekommen
    hidden var mGesehen = 0;           // Scan-Ergebnisse insgesamt

    // Weg zum Verbinden. Auf dem Edge 1050 kam mit Weg A kein Rückruf
    // (Test 19.12.2026), Ursache unbekannt. Darum wechselt das Feld nach
    // jedem Fehlschlag den Weg und merkt sich den, der funktioniert hat.
    //   0 = A: Scan aus, verbinden, 20 s warten (so geht es auf der Fenix 8)
    //   1 = B: Scan aus, verbinden, 60 s warten
    //   2 = C: Scan bleibt an, verbinden, 30 s warten
    //   3 = D: wie A, aber mit Kopplung (SECURE_PAIR_BOND), 40 s warten.
    //          Nur auf dem Edge 1050 (Test, vom Nutzer am 19.12.2026 erlaubt).
    hidden var mWeg = -1;              // -1 = noch nicht aus dem Speicher gelesen
    hidden var mIstEdge = false;       // Edge 1050 (Teilenummer 006-B4440-00)
    hidden var mVerbindeStart = 0;
    hidden var mGeloggt as Array<String> = [] as Array<String>;   // schon protokollierte Geräte
    hidden var mScanStart = 0;
    hidden var mBondIndex = 0;         // nächstes gekoppeltes Gerät ohne Daten, das probiert wird
    hidden var mBondInfo = "";         // für die Anzeige: Anzahl gekoppelter Geräte

    // ---- Schreib-Warteschlange ----
    hidden var mSchlange as Array<ByteArray> = [] as Array<ByteArray>;     // wartende Pakete
    hidden var mAktuell = null;    // Paket, das gerade in Stücken gesendet wird
    hidden var mPos = 0;           // nächste Stelle in mAktuell
    hidden var mBeschaeftigt = false;
    hidden var mSeitWann = 0;
    hidden var mSchreibFehler = 0;
    hidden var mSchreibFehlerGesamt = 0;   // alle Schreibfehler seit dem Laden (für das Log)

    // ---- Empfang ----
    hidden var mPuffer as ByteArray = []b;
    hidden var mMeldungen = 0;     // Zähler nur fürs Protokoll

    // ---- Protokoll ----
    hidden var mSeq = 0;

    // ---- Aufnahme ----
    hidden var mSoll = false;          // soll die Kamera aufnehmen?
    hidden var mIst = null;            // true/false laut Kamera, null = unbekannt
    hidden var mHabenGestartet = false;
    hidden var mRecSeq = null;         // Laufnummer des offenen Start/Stopp-Befehls
    hidden var mRecZiel = false;
    hidden var mRecFrist = 0;
    hidden var mRecVersuche = 0;
    hidden var mRecNaechster = 0;
    hidden var mStartZeit = null;      // Zeitpunkt des bestätigten Starts (zum Selberzählen)

    // ---- Status der Kamera ----
    hidden var mStatusZeit = null;     // wann kam die letzte Status-Meldung
    hidden var mStatusRec = false;
    hidden var mStatusSekunden = 0;
    hidden var mStatusModus = 1;       // 1 = auf Anfrage, 3 = dauernd
    hidden var mStatusNaechster = 0;
    hidden var mStatusOhneAntwort = 0;

    function initialize() {
    }

    // ------------------------------------------------------------------
    // Für den Besitzer
    // ------------------------------------------------------------------

    // Schreibt eine Zeile ins Log. Auf dem Gerät landet sie in
    // GARMIN\APPS\LOGS\OSMOLINK.TXT (die Datei muss schon vorhanden sein).
    function log(text) {
        System.println("OSMO " + (System.getTimer() / 1000) + "s " + text);
    }

    // Kurzer Text für die Anzeige, solange die Kamera gesucht wird.
    function diagnose() {
        if (!mScanAktiv) {
            return mProfilOk ? "Scan aus" : "warte auf BLE";
        }
        return "Scan: " + mGesehen + " / " + mGeloggt.size() + " Ger." + mBondInfo;
    }

    // Demo für den Simulator (Bildschirmfotos der Layouts ohne Kamera):
    // wechselt alle 8 Sekunden zwischen «Bereit», «REC» und «Suche Kamera».
    hidden var mDemo = false;

    function demoEin() {
        mDemo = true;
        mZustand = Z_BEREIT;
    }

    hidden function demoTick() {
        var phase = (System.getTimer() / 8000) % 3;
        mAkku = 78;
        mRestSek = 5400;
        mStatusZeit = System.getTimer();
        mStatusSekunden = 83;
        if (phase == 2) {
            mZustand = Z_SUCHE;
            mScanAktiv = true;
            mGesehen = 42;
        } else {
            mZustand = Z_BEREIT;
            mStatusRec = (phase == 1);
        }
    }

    function start() {
        if (mZustand != Z_AUS) {
            return;
        }
        log("Start (Datenfeld geladen)");
        Math.srand(System.getTimer());
        mUuidDienst = BluetoothLowEnergy.stringToUuid("0000FFF0-0000-1000-8000-00805F9B34FB");
        mUuidNotify = BluetoothLowEnergy.stringToUuid("0000FFF4-0000-1000-8000-00805F9B34FB");
        mUuidWrite = BluetoothLowEnergy.stringToUuid("0000FFF5-0000-1000-8000-00805F9B34FB");
        BluetoothLowEnergy.setDelegate(new KameraDelegate(self));
        mZustand = Z_SUCHE;
        // Scan nach dem Profil-Rückruf. Bleibt der Rückruf aus, nach 5 s trotzdem scannen.
        mWarteBis = System.getTimer() + 5000;
        try {
            // Garmin muss vorher wissen, welche Dienste wir benutzen wollen
            BluetoothLowEnergy.registerProfile({
                :uuid => mUuidDienst,
                :characteristics => [
                    { :uuid => mUuidNotify, :descriptors => [BluetoothLowEnergy.cccdUuid()] },
                    { :uuid => mUuidWrite }
                ]
            });
            log("Profil angemeldet, warte auf Rueckruf");
        } catch (e) {
            log("Profil: Ausnahme " + e.getErrorMessage());
            fehler("BLE Profil");
        }
    }

    function stopp() {
        log("Stopp (Datenfeld beendet)");
        scanAus();
        trennen();
        mZustand = Z_AUS;
    }

    // Sagt der Kamera-Logik, ob aufgenommen werden soll.
    function setzeSoll(soll) {
        if (soll != mSoll) {
            mSoll = soll;
            mRecVersuche = 0;
            mRecFehler = false;
            mRecNaechster = 0;
        }
    }

    // Die Aufnahme nicht mehr steuern: Eine laufende Aufnahme läuft weiter,
    // es geht kein Start und kein Stopp mehr an die Kamera.
    function loslassen() {
        mSoll = false;
        mHabenGestartet = false;
        mRecVersuche = 0;
        mRecFehler = false;
    }

    // Beendet eine laufende Aufnahme auf jeden Fall, auch wenn sie von Hand
    // an der Kamera gestartet wurde (für «Aktivität beendet», falls eingestellt).
    function stoppErzwingen() {
        if (nimmtAuf() == true) {
            mHabenGestartet = true;
        }
        setzeSoll(false);
    }

    function istBereit() {
        return mZustand == Z_BEREIT;
    }

    // Sekunden, die für die Bestätigung an der Kamera noch bleiben (20 bis 0).
    function anmeldeRestSekunden() {
        var rest = (ANMELDE_FENSTER_MS - (System.getTimer() - mAnmeldeStart) + 999) / 1000;
        return (rest < 0) ? 0 : rest;
    }

    // Sekunden seit Beginn der Anmeldung.
    function anmeldeSekunden() {
        return (System.getTimer() - mAnmeldeStart) / 1000;
    }

    // true/false, wenn bekannt ist, ob die Kamera aufnimmt, sonst null.
    function nimmtAuf() {
        if (mZustand != Z_BEREIT) {
            return null;
        }
        if (statusFrisch()) {
            return mStatusRec;
        }
        return mIst;
    }

    // Aufnahmezeit in Sekunden: aus dem Status der Kamera, sonst selbst gezählt.
    function aufnahmeSekunden() {
        if (statusFrisch() && mStatusRec) {
            return mStatusSekunden + (System.getTimer() - mStatusZeit) / 1000;
        }
        if (mStartZeit != null) {
            return (System.getTimer() - mStartZeit) / 1000;
        }
        return 0;
    }

    // Sendet ein GPS-Paket (48 Bytes Nutzdaten). Ist die Warteschlange nicht
    // leer, wird es weggelassen, damit sich nichts aufstaut.
    function sendeGps(nutzdaten) {
        if (mDemo) {
            return true;
        }
        if (mZustand != Z_BEREIT || mAktuell != null || mSchlange.size() > 0) {
            return false;
        }
        einreihen(Dji.paket(0x00, 0x17, Dji.CMD_OHNE_ANTWORT, nutzdaten, naechsteSeq()));
        return true;
    }

    // Muss etwa 1 Mal pro Sekunde aufgerufen werden.
    function tick() {
        var jetzt = System.getTimer();
        if (mDemo) {
            demoTick();
            return;
        }

        // Schutz: Rückruf eines Schreibvorgangs blieb aus
        if (mBeschaeftigt && jetzt - mSeitWann > 3000) {
            schreibFehler("kein Rueckruf nach 3 s");
            mBeschaeftigt = false;
        }
        pumpen();

        if (mZustand == Z_SUCHE) {
            if (!mScanAktiv && jetzt >= mWarteBis) {
                if (!versucheGekoppelte()) {
                    scanEin();
                }
            } else if (mScanAktiv && jetzt - mScanStart >= 30000) {
                // Alle 30 s eine Zeile, damit im Log sicher etwas steht
                mScanStart = jetzt;
                log("Scan laeuft: " + mGesehen + " Ergebnisse, " + mGeloggt.size() + " verschiedene, keine Kamera");
            }
        } else if (mZustand == Z_FEHLER) {
            if (jetzt >= mWarteBis) {
                mZustand = Z_SUCHE;
            }
        } else if (mZustand == Z_VERBINDE || mZustand == Z_ANMELDUNG) {
            if (jetzt > mFrist) {
                if (mZustand == Z_ANMELDUNG && mAnmeldeModus == 0) {
                    mModus1 = true;     // keine Antwort auf Modus 0: nächstes Mal mit Code
                    log("Keine Antwort auf verify_mode 0, naechster Versuch mit verify_mode 1");
                }
                if (mZustand == Z_VERBINDE && mWeg >= 0) {
                    var verbunden = "?";
                    var frei = "?";
                    try {
                        verbunden = (mGeraet != null && mGeraet.isConnected()) ? "ja" : "nein";
                        frei = BluetoothLowEnergy.getAvailableConnectionCount().toString();
                    } catch (ex) {
                    }
                    log("Kein Verbindungs-Rueckruf nach " + ((jetzt - mVerbindeStart) / 1000) + " s mit Weg "
                        + ["A", "B", "C", "D"][mWeg] + ", isConnected " + verbunden + ", freie Verbindungen " + frei
                        + ". Naechster Versuch mit anderem Weg");
                    mWeg = (mWeg + 1) % (mIstEdge ? 4 : 3);
                }
                fehler(mZustand == Z_VERBINDE ? "Verbindung" : "Anmeldung");
            }
        } else if (mZustand == Z_BEREIT) {
            aufnahmeRegeln(jetzt);
            statusRegeln(jetzt);
        }
    }

    // ------------------------------------------------------------------
    // Scan und Verbindung
    // ------------------------------------------------------------------

    function beiProfil(status) {
        log("Profil-Rueckruf, Status " + status);
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            mProfilOk = true;
            mWarteBis = 0;      // tick() startet jetzt den Scan
        } else {
            fehler("BLE Profil");
        }
    }

    function beiScanZustand(zustand, status) {
        log("Scan-Zustand " + zustand + ", Status " + status);
    }

    hidden function scanEin() {
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mScanAktiv = true;
            mGesehen = 0;
            mGeloggt = [] as Array<String>;
            mScanStart = System.getTimer();
            log("Scan gestartet" + (mProfilOk ? "" : " (ohne Profil-Rueckruf)"));
        } catch (e) {
            log("Scan: Ausnahme " + e.getErrorMessage());
            fehler("Scan");
        }
    }

    hidden function scanAus() {
        if (mScanAktiv) {
            mScanAktiv = false;
            try {
                BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_OFF);
            } catch (e) {
            }
        }
    }

    // Bytes als Hex-Text (höchstens «max» Bytes), fürs Log.
    function hex(daten as ByteArray or Null, max as Number) as String {
        if (daten == null) {
            return "-";
        }
        var n = daten.size();
        var t = "";
        for (var i = 0; i < n && i < max; i++) {
            t = t + daten[i].format("%02X");
        }
        return (n > max) ? (t + "..") : t;
    }

    hidden function nameIstOsmo(name as String or Null) as Boolean {
        return name != null && name.toUpper().find("OSMO") != null;
    }

    // Erkennt eine DJI-Kamera am Werbe-Paket. Gibt den Grund zurück oder null.
    // Mehrere Wege, weil Garmin die Werbedaten je nach Gerät anders liefert:
    //   Name enthält «OSMO» (Osmo 360 II wirbt als «OSMO360»),
    //   Hersteller 0x08AA mit 0xFA an Stelle 2 (Osmo 360 II im Test: 1A 00 FA ...),
    //   Dienst FFF0, oder dasselbe direkt aus den Rohdaten gelesen.
    hidden function erkenne(ergebnis, name as String or Null, roh as ByteArray or Null) {
        if (nameIstOsmo(name)) {
            return "Name";
        }
        try {
            var it = ergebnis.getManufacturerSpecificDataIterator();
            for (var e = it.next(); e != null; e = it.next()) {
                var daten = e.get(:data) as ByteArray or Null;
                var firma = e.get(:companyId);
                if (daten != null) {
                    if (firma != null && firma == DJI_HERSTELLER && daten.size() >= 3 && daten[2] == 0xFA) {
                        return "Hersteller";
                    }
                    // Anordnung mit Hersteller-Nummer in den Daten (AA 08 .. .. FA)
                    if (daten.size() >= 5 && daten[0] == 0xAA && daten[1] == 0x08 && daten[4] == 0xFA) {
                        return "Hersteller2";
                    }
                }
            }
        } catch (ex) {
        }
        try {
            var uuids = ergebnis.getServiceUuids();
            for (var u = uuids.next(); u != null; u = uuids.next()) {
                if (u.equals(mUuidDienst)) {
                    return "Dienst";
                }
            }
        } catch (ex) {
        }
        return (roh == null) ? null : erkenneRoh(roh);
    }

    // Liest die Rohdaten des Werbe-Pakets: Folge aus [Länge][Typ][Daten...].
    hidden function erkenneRoh(roh as ByteArray) {
        var n = roh.size();
        var i = 0;
        while (i + 1 < n) {
            var len = roh[i];
            if (len == 0 || i + len >= n) {
                break;
            }
            var typ = roh[i + 1];
            if (typ == 0xFF && len >= 6 && roh[i + 2] == 0xAA && roh[i + 3] == 0x08 && roh[i + 6] == 0xFA) {
                return "Roh-Hersteller";
            }
            if (typ == 0x08 || typ == 0x09) {
                var name = "";
                for (var k = i + 2; k <= i + len; k++) {
                    name = name + roh[k].toChar();
                }
                if (nameIstOsmo(name)) {
                    return "Roh-Name";
                }
            }
            if (typ == 0x02 || typ == 0x03) {
                for (var k = i + 2; k + 1 <= i + len; k += 2) {
                    if (roh[k] == 0xF0 && roh[k + 1] == 0xFF) {
                        return "Roh-Dienst";
                    }
                }
            }
            i += len + 1;
        }
        return null;
    }

    // Gekoppelte Geräte: Hat die Uhr die Kamera schon einmal gekoppelt, führt
    // sie sie in einer eigenen Liste. Vermutung nach den Tests vom 19.12.2026:
    // Solche Geräte erscheinen im Scan nicht mehr. Darum zuerst diese Liste
    // prüfen und direkt verbinden (so macht es auch die Referenz).
    // Gibt true zurück, wenn ein Verbindungsversuch gestartet wurde.
    hidden function versucheGekoppelte() {
        if (!(BluetoothLowEnergy has :getBondedDevices)) {
            log("Gekoppelte: Funktion fehlt auf diesem Geraet");
            return false;
        }
        var kandidat = null;
        var grundK = null;
        var ohneDaten = [];
        var anzahl = 0;
        try {
            var it = BluetoothLowEnergy.getBondedDevices();
            for (var e = (it == null) ? null : it.next(); e != null; e = it.next()) {
                anzahl++;
                var name = null;
                var roh = null;
                try {
                    name = e.getDeviceName();
                } catch (ex) {
                }
                try {
                    roh = e.getRawData();
                } catch (ex) {
                }
                var grund = erkenne(e, name, roh);
                log("Gekoppelt " + anzahl + ": Name=" + ((name != null) ? name : "?") + " roh=" + hex(roh, 31)
                    + ((grund != null) ? (" => KAMERA (" + grund + ")") : ""));
                if (grund != null && kandidat == null) {
                    kandidat = e;
                    grundK = grund;
                } else if (grund == null && name == null && (roh == null || roh.size() == 0)) {
                    ohneDaten.add(e);
                }
            }
        } catch (ex) {
            log("Gekoppelte: Ausnahme " + ex.getErrorMessage());
        }
        mBondInfo = " K" + anzahl;
        var frei = "?";
        try {
            frei = BluetoothLowEnergy.getAvailableConnectionCount().toString();
        } catch (ex) {
        }
        log("Gekoppelte Geraete: " + anzahl + ", freie Verbindungen " + frei);
        if (kandidat == null && ohneDaten.size() > 0) {
            // Gerät ohne Namen und ohne Daten: reihum probieren. Ob es die
            // Kamera ist, zeigt sich nach dem Verbinden am Dienst FFF0.
            // Nach jeder Runde einmal normal scannen.
            if (mBondIndex >= ohneDaten.size()) {
                mBondIndex = 0;
                return false;
            }
            kandidat = ohneDaten[mBondIndex];
            grundK = "gekoppelt ohne Daten, Versuch " + (mBondIndex + 1);
            mBondIndex++;
        }
        if (kandidat == null) {
            return false;
        }
        mZustand = Z_VERBINDE;
        mFrist = System.getTimer() + 20000;
        try {
            mGeraet = BluetoothLowEnergy.pairDevice(kandidat);
            log("Verbinde mit gekoppeltem Geraet (" + grundK + "), Geraet " + ((mGeraet != null) ? "da" : "null"));
        } catch (ex) {
            log("pairDevice (gekoppelt): Ausnahme " + ex.getErrorMessage());
            mGeraet = null;
        }
        if (mGeraet == null) {
            fehler("Verbindung");
        }
        return true;
    }

    // Protokolliert jedes neue Gerät einmal (höchstens 30 pro Scan).
    hidden function geraetLoggen(ergebnis, name as String or Null, roh as ByteArray or Null, grund) {
        var text = "roh=" + hex(roh, 31);
        try {
            var it = ergebnis.getManufacturerSpecificDataIterator();
            for (var e = it.next(); e != null; e = it.next()) {
                var firma = e.get(:companyId);
                text = text + " herst=" + ((firma != null) ? firma.format("%04X") : "?")
                    + ":" + hex(e.get(:data) as ByteArray or Null, 12);
            }
        } catch (ex) {
            text = text + " herst=Ausnahme";
        }
        try {
            var uuids = ergebnis.getServiceUuids();
            for (var u = uuids.next(); u != null; u = uuids.next()) {
                text = text + " dienst=" + u.toString();
            }
        } catch (ex) {
            text = text + " dienst=Ausnahme";
        }
        var schluessel = ((name != null) ? name : "?") + " " + text;
        for (var i = 0; i < mGeloggt.size(); i++) {
            if (mGeloggt[i].equals(schluessel)) {
                return;
            }
        }
        if (mGeloggt.size() >= 30 && grund == null) {
            return;
        }
        if (mGeloggt.size() < 30) {
            mGeloggt.add(schluessel);
        }
        log("Geraet: Name=" + ((name != null) ? name : "?") + " rssi=" + ergebnis.getRssi() + " " + text
            + ((grund != null) ? (" => KAMERA (" + grund + ")") : ""));
    }

    function beiScan(ergebnisse) {
        if (mZustand != Z_SUCHE || !mScanAktiv) {
            return;
        }
        for (var e = ergebnisse.next(); e != null; e = ergebnisse.next()) {
            mGesehen++;
            var name = null;
            var roh = null;
            try {
                name = e.getDeviceName();
            } catch (ex) {
            }
            try {
                roh = e.getRawData();
            } catch (ex) {
            }
            var grund = erkenne(e, name, roh);
            geraetLoggen(e, name, roh, grund);
            if (grund != null) {
                if (mWeg < 0) {
                    try {
                        mIstEdge = "006-B4440-00".equals(System.getDeviceSettings().partNumber);
                    } catch (ex) {
                    }
                    // Edge: A und B sind dort schon ohne Erfolg getestet, darum mit C beginnen
                    mWeg = mIstEdge ? 2 : 0;
                    try {
                        var w = Application.Storage.getValue("weg");
                        if (w instanceof Lang.Number && w >= 0 && w <= (mIstEdge ? 3 : 2)) {
                            mWeg = w;
                        }
                    } catch (ex) {
                    }
                }
                if (mWeg != 2) {
                    scanAus();
                }
                mZustand = Z_VERBINDE;
                mVerbindeStart = System.getTimer();
                mFrist = mVerbindeStart + [20000, 60000, 30000, 40000][mWeg];
                try {
                    if (BluetoothLowEnergy has :setConnectionStrategy) {
                        BluetoothLowEnergy.setConnectionStrategy((mWeg == 3)
                            ? BluetoothLowEnergy.CONNECTION_STRATEGY_SECURE_PAIR_BOND
                            : BluetoothLowEnergy.CONNECTION_STRATEGY_DEFAULT);
                    }
                } catch (ex) {
                    log("setConnectionStrategy: Ausnahme " + ex.getErrorMessage());
                }
                var frei = "?";
                try {
                    frei = BluetoothLowEnergy.getAvailableConnectionCount().toString();
                } catch (ex) {
                }
                try {
                    mGeraet = BluetoothLowEnergy.pairDevice(e);
                    log("Verbinde (pairDevice), Weg " + ["A", "B", "C", "D (Kopplung)"][mWeg] + ", freie Verbindungen vorher " + frei
                        + ", Geraet " + ((mGeraet != null) ? "da" : "null"));
                } catch (ex) {
                    log("pairDevice: Ausnahme " + ex.getErrorMessage());
                    mGeraet = null;
                }
                if (mGeraet == null) {
                    fehler("Verbindung");
                }
                return;
            }
        }
    }

    function beiVerbindung(geraet, zustand) {
        log("Verbindungs-Rueckruf, Zustand " + zustand);
        if (zustand == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            scanAus();
            if (mZustand == Z_VERBINDE && mWeg >= 0) {
                log("Verbunden nach " + ((System.getTimer() - mVerbindeStart) / 1000.0).format("%.1f")
                    + " s mit Weg " + ["A", "B", "C", "D"][mWeg]);
                try {
                    Application.Storage.setValue("weg", mWeg);
                } catch (ex) {
                }
            }
            mGeraet = geraet;
            einrichten();
        } else if (zustand == BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED) {
            // Kopplung bei Garmin lösen, damit der nächste Scan sauber neu
            // verbindet. Annahme: ohne das bleibt das Gerät bei Garmin
            // «gekoppelt» und belegt einen Platz (nicht getestet).
            trennen();
            if (mZustand != Z_AUS && mZustand != Z_FEHLER) {
                mZustand = Z_SUCHE;
                mWarteBis = System.getTimer() + 3000;
            }
        }
    }

    // Nach dem Verbinden: Characteristics holen, Notify einschalten, anmelden.
    hidden function einrichten() {
        try {
            var dienst = mGeraet.getService(mUuidDienst);
            var notify = (dienst == null) ? null : dienst.getCharacteristic(mUuidNotify);
            mSchreib = (dienst == null) ? null : dienst.getCharacteristic(mUuidWrite);
            var cccd = (notify == null) ? null : notify.getDescriptor(BluetoothLowEnergy.cccdUuid());
            log("Dienst FFF0 " + ((dienst != null) ? "da" : "FEHLT") + ", FFF4 " + ((notify != null) ? "da" : "FEHLT")
                + ", FFF5 " + ((mSchreib != null) ? "da" : "FEHLT") + ", CCCD " + ((cccd != null) ? "da" : "FEHLT"));
            if (mSchreib == null || cccd == null) {
                fehler("Kein DJI-Dienst");
                return;
            }
            mPuffer = []b;
            mSchlange = [] as Array<ByteArray>;
            mAktuell = null;
            mMeldungen = 0;

            // Notify einschalten. Der Rückruf (beiGeschrieben) gibt die
            // Warteschlange frei; erst dann geht die Anmeldung hinaus.
            cccd.requestWrite([0x01, 0x00]b);
            mBeschaeftigt = true;
            mSeitWann = System.getTimer();

            anmelden();
        } catch (e) {
            log("Einrichten: Ausnahme " + e.getErrorMessage());
            fehler("Einrichten");
        }
    }

    // Eigene Kennung (device_id und Adresse) einmal erzeugen und in der Uhr
    // speichern. Sie muss bei jedem Start gleich sein, sonst kennt uns die
    // Kamera nicht wieder (Annahme, siehe docs/protokoll-zusammenfassung.md).
    hidden function ladeKennung() {
        if (mGeraeteId != null && mAdresse != null) {
            return;
        }
        var id = null;
        var adr = null;
        var gek = null;
        try {
            id = Application.Storage.getValue("gid");
            adr = Application.Storage.getValue("mac");
            gek = Application.Storage.getValue("gekoppelt");
        } catch (e) {
            log("Speicher lesen: Ausnahme " + e.getErrorMessage());
        }
        if (id instanceof Lang.Number && adr instanceof Lang.Array && adr.size() == 6) {
            mGeraeteId = id;
            mAdresse = new [6]b;
            for (var i = 0; i < 6; i++) {
                mAdresse[i] = (adr[i] as Lang.Number) & 0xFF;
            }
            mGekoppelt = (gek == true);
            log("Kennung geladen: ID " + mGeraeteId.format("%08X") + ", Adresse " + hex(mAdresse, 6)
                + ", gekoppelt " + (mGekoppelt ? "ja" : "nein"));
            return;
        }
        Math.srand(Time.now().value() ^ System.getTimer());
        mGeraeteId = ((Math.rand() & 0xFFFF) << 16) | (Math.rand() & 0xFFFF);
        mAdresse = new [6]b;
        var liste = new [6];
        for (var i = 0; i < 6; i++) {
            mAdresse[i] = Math.rand() & 0xFF;
            liste[i] = mAdresse[i];
        }
        mGekoppelt = false;
        var gespeichert = false;
        try {
            Application.Storage.setValue("gid", mGeraeteId);
            Application.Storage.setValue("mac", liste);
            Application.Storage.setValue("gekoppelt", false);
            gespeichert = true;
        } catch (e) {
            log("Speicher schreiben: Ausnahme " + e.getErrorMessage());
        }
        log("Kennung NEU erzeugt: ID " + mGeraeteId.format("%08X") + ", Adresse " + hex(mAdresse, 6)
            + ", gespeichert " + (gespeichert ? "ja" : "NEIN"));
    }

    // Anmeldung senden. Zuerst verify_mode 0 (Kamera schaut nach, ob sie uns
    // kennt). verify_mode 1 (mit Code) nur bei der allerersten Kopplung oder
    // wenn die Kamera Modus 0 vorher abgelehnt hat.
    hidden function anmelden() {
        ladeKennung();
        mAnmeldeModus = (mGekoppelt && !mModus1) ? 0 : 1;
        mModus1 = false;
        mCode = (Math.rand() & 0x7FFFFFFF) % 10000;
        mZustand = Z_ANMELDUNG;
        mAnmeldeStart = System.getTimer();
        mFrist = mAnmeldeStart + 35000;
        einreihen(Dji.paket(0x00, 0x19, Dji.CMD_ANTWORT_PFLICHT,
            Dji.nutzdatenVerbinden(mGeraeteId, mAdresse, mAnmeldeModus, mCode), naechsteSeq()));
        log("Anmeldung gesendet: verify_mode " + mAnmeldeModus + ", Code " + mCode
            + ", ID " + mGeraeteId.format("%08X") + ", Adresse " + hex(mAdresse, 6));
    }

    // Die Kamera hat abgelehnt. War es Modus 0, sofort noch einmal mit
    // Modus 1 (Code) versuchen. Sonst Fehler und später neu suchen.
    hidden function abgelehnt(grund) {
        var sek = (System.getTimer() - mAnmeldeStart) / 1000.0;
        log("Kamera lehnt ab: " + grund + ", verify_mode " + mAnmeldeModus + ", nach " + sek.format("%.1f") + " s");
        if (mAnmeldeModus == 0) {
            mModus1 = true;     // gilt auch, falls die Verbindung jetzt abbricht
            log("Neuer Versuch mit verify_mode 1 (Code)");
            anmelden();
        } else {
            fehler("Abgelehnt");
        }
    }

    hidden function trennen() {
        if (mGeraet != null) {
            try {
                BluetoothLowEnergy.unpairDevice(mGeraet);
            } catch (e) {
            }
        }
        aufraeumen();
    }

    hidden function aufraeumen() {
        mGeraet = null;
        mSchreib = null;
        mSchlange = [] as Array<ByteArray>;
        mAktuell = null;
        mBeschaeftigt = false;
        mPuffer = []b;
        mRecSeq = null;
        mIst = null;
        mStatusZeit = null;
        mAkku = null;
        mRestSek = null;
        mStatusModus = 1;
        mStatusOhneAntwort = 0;
    }

    // Fehler merken, trennen, nach 10 Sekunden neu suchen.
    hidden function fehler(text) {
        log("Fehler: " + text + " (gesehen " + mGesehen + ")");
        mFehlerText = text;
        scanAus();
        mZustand = Z_FEHLER;
        mWarteBis = System.getTimer() + 10000;
        trennen();
    }

    // ------------------------------------------------------------------
    // Schreib-Warteschlange
    // ------------------------------------------------------------------

    hidden function naechsteSeq() {
        mSeq = (mSeq + 1) & 0xFFFF;
        return mSeq;
    }

    hidden function einreihen(paket) {
        if (mSchlange.size() < 6) {
            mSchlange.add(paket);
        }
        pumpen();
    }

    // Sendet das nächste Stück (höchstens 20 Bytes), wenn gerade kein
    // Schreibvorgang läuft. Das folgende Stück geht erst nach dem Rückruf.
    hidden function pumpen() {
        if (mBeschaeftigt || mSchreib == null) {
            return;
        }
        if (mAktuell == null) {
            if (mSchlange.size() == 0) {
                return;
            }
            mAktuell = mSchlange[0];
            mSchlange = mSchlange.slice(1, null);
            mPos = 0;
        }
        var ende = mPos + STUECK;
        if (ende > mAktuell.size()) {
            ende = mAktuell.size();
        }
        try {
            mSchreib.requestWrite(mAktuell.slice(mPos, ende),
                { :writeType => BluetoothLowEnergy.WRITE_TYPE_WITH_RESPONSE });
            mBeschaeftigt = true;
            mSeitWann = System.getTimer();
            mSchreibFehler = 0;
            mPos = ende;
            if (mPos >= mAktuell.size()) {
                mAktuell = null;
            }
        } catch (e) {
            // Nicht sofort wiederholen (tick() versucht es erneut).
            // Nach 5 Fehlern das Paket verwerfen.
            mSchreibFehler++;
            schreibFehler("Ausnahme " + e.getErrorMessage());
            if (mSchreibFehler >= 5) {
                mSchreibFehler = 0;
                mAktuell = null;
            }
        }
    }

    // Schreibfehler zählen. Die ersten 10 kommen einzeln ins Log.
    function schreibFehler(text) {
        mSchreibFehlerGesamt++;
        if (mSchreibFehlerGesamt <= 10) {
            log("Schreibfehler " + mSchreibFehlerGesamt + ": " + text);
        }
    }

    function schreibFehlerAnzahl() {
        return mSchreibFehlerGesamt;
    }

    // Rückruf: ein Schreibvorgang ist fertig.
    function beiGeschrieben() {
        mBeschaeftigt = false;
        pumpen();
    }

    // ------------------------------------------------------------------
    // Empfang
    // ------------------------------------------------------------------

    // Rückruf: Meldung der Kamera (kann ein Stück eines Pakets sein).
    function beiMeldung(wert) {
        if (wert == null) {
            return;
        }
        if (mMeldungen < 12) {
            // Nur die ersten Meldungen protokollieren (Grösse zeigt, ob
            // Garmin ganze Pakete oder Stücke liefert).
            mMeldungen++;
            log("RX " + wert.size() + " " + hex(wert, 20));
        }
        mPuffer.addAll(wert);
        try {
            puffer_auswerten();
        } catch (e) {
            mPuffer = []b;
        }
    }

    // Sucht vollständige Pakete im Puffer. Ein 0xAA gilt erst als Anfang,
    // wenn die CRC-16 des Kopfs stimmt (die Kamera schickt auch 0x55-Pakete,
    // die zufällig 0xAA enthalten können).
    hidden function puffer_auswerten() {
        var n = mPuffer.size();
        var i = 0;
        while (i < n) {
            if (mPuffer[i] != Dji.SOF) {
                i++;
                continue;
            }
            if (n - i < Dji.KOPF_LAENGE) {
                break;      // Kopf noch nicht vollständig
            }
            var laenge = (mPuffer[i + 1] | (mPuffer[i + 2] << 8)) & 0x03FF;
            if (laenge < Dji.MIN_LAENGE || laenge > Dji.MAX_LAENGE
                    || Dji.crc16(mPuffer, i, 10) != (mPuffer[i + 10] | (mPuffer[i + 11] << 8))) {
                i++;        // zufälliges 0xAA
                continue;
            }
            if (n - i < laenge) {
                break;      // Rest fehlt noch
            }
            if (Dji.crc32(mPuffer, i, laenge - 4) == Dji.lies32(mPuffer, i + laenge - 4)) {
                paketVerarbeiten(i, laenge);
            }
            i += laenge;
        }
        mPuffer = (i >= n) ? []b : mPuffer.slice(i, null);
    }

    // Wertet ein geprüftes Paket aus, das im Puffer an Stelle «a» beginnt.
    hidden function paketVerarbeiten(a, laenge) {
        var istAntwort = (mPuffer[a + 3] & 0x20) != 0;
        var seq = mPuffer[a + 8] | (mPuffer[a + 9] << 8);
        var cmdSet = mPuffer[a + 12];
        var cmdId = mPuffer[a + 13];
        var d = a + 14;                 // Beginn der Nutzdaten
        var nLen = laenge - 18;         // Länge der Nutzdaten

        if (cmdSet == 0x00 && cmdId == 0x19) {
            if (istAntwort) {
                // Sofortige Antwort auf unsere Anfrage: ret_code an Stelle 4
                if (mZustand == Z_ANMELDUNG && nLen >= 5 && mPuffer[d + 4] != 0) {
                    abgelehnt("ret_code " + mPuffer[d + 4]);
                }
            } else if (mZustand == Z_ANMELDUNG && nLen >= 29) {
                // Anfrage der Kamera: verify_mode 2, verify_data 0 = erlaubt
                var modus = mPuffer[d + 26];
                var daten = mPuffer[d + 27] | (mPuffer[d + 28] << 8);
                if (modus == 2 && daten == 0) {
                    // Antwort mit derselben Laufnummer
                    einreihen(Dji.paket(0x00, 0x19, Dji.ACK_OHNE_ANTWORT,
                        Dji.nutzdatenVerbindenAntwort(mGeraeteId), seq));
                    var ms = System.getTimer() - mAnmeldeStart;
                    // Ob die Kamera den Code gezeigt hat, meldet sie nicht.
                    // Wir schliessen es aus der Zeit: unter 8 s = ohne Code.
                    log("Kamera nimmt an: verify_mode " + mAnmeldeModus + ", nach " + (ms / 1000.0).format("%.1f") + " s, "
                        + ((ms < 8000) ? "ohne Code (Annahme aus der Zeit)" : "vermutlich mit Code bestaetigt"));
                    if (!mGekoppelt) {
                        mGekoppelt = true;
                        try {
                            Application.Storage.setValue("gekoppelt", true);
                        } catch (e) {
                            log("Speicher schreiben: Ausnahme " + e.getErrorMessage());
                        }
                    }
                    mZustand = Z_BEREIT;
                    mIst = null;
                    mRecVersuche = 0;
                    mRecFehler = false;
                    mStatusNaechster = System.getTimer() + 1000;
                    log("bereit");
                } else {
                    abgelehnt("verify_mode " + modus + ", verify_data " + daten);
                }
            }
        } else if (cmdSet == 0x1D && cmdId == 0x03 && istAntwort) {
            // Antwort auf Aufnahme Start/Stopp: erstes Byte 0 = OK
            if (mRecSeq != null && seq == mRecSeq) {
                mRecSeq = null;
                if (nLen >= 1 && mPuffer[d] == 0) {
                    mIst = mRecZiel;
                    mRecVersuche = 0;
                    mStartZeit = mRecZiel ? System.getTimer() : null;
                }
            }
        } else if (cmdSet == 0x1D && cmdId == 0x02 && !istAntwort && nLen >= 38) {
            // Status der Kamera: [1] Status (3 = Aufnahme, 5 = Vor-Aufnahme),
            // [5-6] Aufnahmezeit in s, [37] Akku in %
            var st = mPuffer[d + 1];
            mStatusRec = (st == 0x03 || st == 0x05);
            mStatusSekunden = mPuffer[d + 5] | (mPuffer[d + 6] << 8);
            mAkku = mPuffer[d + 37];
            // [23-26] restliche Aufnahmezeit in Sekunden
            mRestSek = mPuffer[d + 23] | (mPuffer[d + 24] << 8) | (mPuffer[d + 25] << 16) | ((mPuffer[d + 26] & 0x7F) << 24);
            mStatusZeit = System.getTimer();
            mStatusOhneAntwort = 0;
        }
        // Alles andere (1D06, Versions-Abfrage der Kamera usw.) wird ignoriert.
    }

    // ------------------------------------------------------------------
    // Aufnahme und Status
    // ------------------------------------------------------------------

    hidden function statusFrisch() {
        return mStatusZeit != null && System.getTimer() - mStatusZeit < STATUS_FRISCH_MS;
    }

    // Sorgt dafür, dass die Kamera das tut, was mSoll verlangt.
    hidden function aufnahmeRegeln(jetzt) {
        // Offener Befehl: auf Antwort warten (bis 5 s)
        if (mRecSeq != null) {
            if (jetzt > mRecFrist) {
                mRecSeq = null;
            }
            return;
        }
        var ist = nimmtAuf();
        var noetig = false;
        if (mSoll) {
            noetig = (ist != true);
        } else {
            // Stoppen nur, wenn wir selbst gestartet haben. So bleibt eine
            // von Hand gestartete Aufnahme ohne Aktivität unberührt.
            noetig = mHabenGestartet && (ist != false);
        }
        if (!noetig) {
            if (!mSoll) {
                mHabenGestartet = false;
                mStartZeit = null;
            }
            mRecFehler = false;
            return;
        }
        if (mRecVersuche >= 3) {
            mRecFehler = true;      // aufgeben, bis sich mSoll ändert
            return;
        }
        if (jetzt < mRecNaechster || mAktuell != null || mSchlange.size() > 0) {
            return;
        }
        mRecVersuche++;
        mRecZiel = mSoll;
        mRecSeq = naechsteSeq();
        mRecFrist = jetzt + 5000;
        mRecNaechster = jetzt + 8000;
        if (mSoll) {
            mHabenGestartet = true;
        }
        log(mSoll ? "Aufnahme Start" : "Aufnahme Stopp");
        einreihen(Dji.paket(0x1D, 0x03, Dji.CMD_ANTWORT_MOEGLICH,
            Dji.nutzdatenAufnahme(mSoll), mRecSeq));
    }

    // Fragt den Status der Kamera ab (Akku, Aufnahmezeit).
    hidden function statusRegeln(jetzt) {
        if (mStatusModus == 0 || jetzt < mStatusNaechster) {
            return;
        }
        if (mAktuell != null || mSchlange.size() > 0) {
            return;
        }
        if (mStatusModus == 3) {
            // Dauer-Abo läuft. Kommt 30 s lang nichts: aufgeben, selbst zählen.
            if (!statusFrisch() && mStatusOhneAntwort > 0) {
                mStatusModus = 0;
                log("Status: kein Empfang");
            }
            mStatusOhneAntwort = 1;
            mStatusNaechster = jetzt + 30000;
            return;
        }
        // Modus 1: einzelne Abfrage. Nach 3 Abfragen ohne Antwort auf Dauer-Abo wechseln.
        if (mStatusOhneAntwort >= 3) {
            mStatusModus = 3;
            mStatusOhneAntwort = 0;
            mStatusNaechster = jetzt + 30000;
            log("Status: Dauer-Abo");
        } else {
            mStatusOhneAntwort++;
            mStatusNaechster = jetzt + STATUS_ABSTAND_MS;
        }
        einreihen(Dji.paket(0x1D, 0x05, Dji.CMD_OHNE_ANTWORT,
            Dji.nutzdatenStatusAbo(mStatusModus), naechsteSeq()));
    }
}
