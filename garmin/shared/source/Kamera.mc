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

import Toybox.BluetoothLowEnergy;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;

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

    function onScanResults(ergebnisse) {
        mKamera.beiScan(ergebnisse);
    }

    function onConnectedStateChanged(geraet, zustand) {
        mKamera.beiVerbindung(geraet, zustand);
    }

    function onCharacteristicChanged(merkmal, wert) {
        mKamera.beiMeldung(wert);
    }

    function onCharacteristicWrite(merkmal, status) {
        mKamera.beiGeschrieben();
    }

    function onDescriptorWrite(descriptor, status) {
        mKamera.beiGeschrieben();
    }
}

class Kamera {

    // ---- Zustand, den die Anzeige lesen darf ----
    var mZustand = Z_AUS;
    var mCode = 0;                 // Code, den die Kamera evtl. anzeigt
    var mFehlerText = "";
    var mAkku = null;              // Akku der Kamera in %, null = unbekannt
    var mAnmeldeStart = 0;         // Beginn der Anmeldung (System.getTimer)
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

    // ---- Schreib-Warteschlange ----
    hidden var mSchlange as Array<ByteArray> = [] as Array<ByteArray>;     // wartende Pakete
    hidden var mAktuell = null;    // Paket, das gerade in Stücken gesendet wird
    hidden var mPos = 0;           // nächste Stelle in mAktuell
    hidden var mBeschaeftigt = false;
    hidden var mSeitWann = 0;
    hidden var mSchreibFehler = 0;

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

    function start() {
        if (mZustand != Z_AUS) {
            return;
        }
        Math.srand(System.getTimer());
        mUuidDienst = BluetoothLowEnergy.stringToUuid("0000FFF0-0000-1000-8000-00805F9B34FB");
        mUuidNotify = BluetoothLowEnergy.stringToUuid("0000FFF4-0000-1000-8000-00805F9B34FB");
        mUuidWrite = BluetoothLowEnergy.stringToUuid("0000FFF5-0000-1000-8000-00805F9B34FB");
        BluetoothLowEnergy.setDelegate(new KameraDelegate(self));
        mZustand = Z_SUCHE;
        mWarteBis = System.getTimer() + 600000;   // Scan erst nach dem Profil-Rückruf
        try {
            // Garmin muss vorher wissen, welche Dienste wir benutzen wollen
            BluetoothLowEnergy.registerProfile({
                :uuid => mUuidDienst,
                :characteristics => [
                    { :uuid => mUuidNotify, :descriptors => [BluetoothLowEnergy.cccdUuid()] },
                    { :uuid => mUuidWrite }
                ]
            });
        } catch (e) {
            fehler("BLE Profil");
        }
    }

    function stopp() {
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
        if (mZustand != Z_BEREIT || mAktuell != null || mSchlange.size() > 0) {
            return false;
        }
        einreihen(Dji.paket(0x00, 0x17, Dji.CMD_OHNE_ANTWORT, nutzdaten, naechsteSeq()));
        return true;
    }

    // Muss etwa 1 Mal pro Sekunde aufgerufen werden.
    function tick() {
        var jetzt = System.getTimer();

        // Schutz: Rückruf eines Schreibvorgangs blieb aus
        if (mBeschaeftigt && jetzt - mSeitWann > 3000) {
            mBeschaeftigt = false;
        }
        pumpen();

        if (mZustand == Z_SUCHE) {
            if (!mScanAktiv && jetzt >= mWarteBis) {
                scanEin();
            }
        } else if (mZustand == Z_FEHLER) {
            if (jetzt >= mWarteBis) {
                mZustand = Z_SUCHE;
            }
        } else if (mZustand == Z_VERBINDE || mZustand == Z_ANMELDUNG) {
            if (jetzt > mFrist) {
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
        if (status == BluetoothLowEnergy.STATUS_SUCCESS) {
            mWarteBis = 0;      // tick() startet jetzt den Scan
        } else {
            fehler("BLE Profil");
        }
    }

    hidden function scanEin() {
        try {
            BluetoothLowEnergy.setScanState(BluetoothLowEnergy.SCAN_STATE_SCANNING);
            mScanAktiv = true;
        } catch (e) {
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

    // Erkennt eine DJI-Kamera am Werbe-Paket: Hersteller 0x08AA und an
    // Stelle 2 der Daten der Wert 0xFA (Osmo 360 II im Test: 1A 00 FA ...).
    hidden function istDjiKamera(ergebnis) {
        try {
            var it = ergebnis.getManufacturerSpecificDataIterator();
            for (var e = it.next(); e != null; e = it.next()) {
                var daten = e.get(:data) as ByteArray or Null;
                var firma = e.get(:companyId);
                if (daten != null && firma != null && firma == DJI_HERSTELLER
                        && daten.size() >= 3 && daten[2] == 0xFA) {
                    return true;
                }
            }
        } catch (ex) {
        }
        return false;
    }

    function beiScan(ergebnisse) {
        if (mZustand != Z_SUCHE || !mScanAktiv) {
            return;
        }
        for (var e = ergebnisse.next(); e != null; e = ergebnisse.next()) {
            if (istDjiKamera(e)) {
                scanAus();
                mZustand = Z_VERBINDE;
                mFrist = System.getTimer() + 20000;
                try {
                    mGeraet = BluetoothLowEnergy.pairDevice(e);
                } catch (ex) {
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
        if (zustand == BluetoothLowEnergy.CONNECTION_STATE_CONNECTED) {
            mGeraet = geraet;
            einrichten();
        } else if (zustand == BluetoothLowEnergy.CONNECTION_STATE_DISCONNECTED) {
            System.println("OSMO getrennt");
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

            // Anmeldung: verify_mode 1. Eine neue Kamera zeigt den Code,
            // eine bekannte nimmt nach ca. 3 s ohne Code an (Test 19.12.2026).
            mCode = (Math.rand() & 0x7FFFFFFF) % 10000;
            mZustand = Z_ANMELDUNG;
            mAnmeldeStart = System.getTimer();
            mFrist = mAnmeldeStart + 35000;
            einreihen(Dji.paket(0x00, 0x19, Dji.CMD_ANTWORT_PFLICHT,
                Dji.nutzdatenVerbinden(1, mCode), naechsteSeq()));
            System.println("OSMO Anmeldung, Code " + mCode);
        } catch (e) {
            fehler("Einrichten");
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
        mStatusModus = 1;
        mStatusOhneAntwort = 0;
    }

    // Fehler merken, trennen, nach 10 Sekunden neu suchen.
    hidden function fehler(text) {
        System.println("OSMO Fehler: " + text);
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
            if (mSchreibFehler >= 5) {
                mSchreibFehler = 0;
                mAktuell = null;
            }
        }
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
            System.println("OSMO RX " + wert.size());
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
                    fehler("Abgelehnt");
                }
            } else if (mZustand == Z_ANMELDUNG && nLen >= 29) {
                // Anfrage der Kamera: verify_mode 2, verify_data 0 = erlaubt
                var modus = mPuffer[d + 26];
                var daten = mPuffer[d + 27] | (mPuffer[d + 28] << 8);
                if (modus == 2 && daten == 0) {
                    // Antwort mit derselben Laufnummer
                    einreihen(Dji.paket(0x00, 0x19, Dji.ACK_OHNE_ANTWORT,
                        Dji.nutzdatenVerbindenAntwort(), seq));
                    mZustand = Z_BEREIT;
                    mIst = null;
                    mRecVersuche = 0;
                    mRecFehler = false;
                    mStatusNaechster = System.getTimer() + 1000;
                    System.println("OSMO bereit");
                } else {
                    fehler("Abgelehnt");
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
        System.println(mSoll ? "OSMO Start" : "OSMO Stopp");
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
                System.println("OSMO Status: kein Empfang");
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
            System.println("OSMO Status: Dauer-Abo");
        } else {
            mStatusOhneAntwort++;
            mStatusNaechster = jetzt + STATUS_ABSTAND_MS;
        }
        einreihen(Dji.paket(0x1D, 0x05, Dji.CMD_OHNE_ANTWORT,
            Dji.nutzdatenStatusAbo(mStatusModus), naechsteSeq()));
    }
}
