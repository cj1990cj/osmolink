// ============================================================================
// DjiProtokoll.mc – Paketaufbau und Prüfsummen des DJI R SDK Protokolls.
//
// 1:1 aus tools/dji_protocol.py übertragen (dort stehen die Quellen in der
// DJI-Doku). Reine Rechenlogik, kein Bluetooth.
// Alle Zahlen im Paket: kleinstes Byte zuerst (little-endian).
// ============================================================================

import Toybox.Lang;

module Dji {

    const SOF = 0xAA;                 // Start-Byte jedes Pakets
    const KOPF_LAENGE = 12;           // SOF bis CRC-16
    const MIN_LAENGE = 16;            // Kopf + CRC-32, ohne Daten
    const MAX_LAENGE = 256;           // Längere Pakete erwarten wir nicht (Schutz für den Speicher)

    // CmdType
    const CMD_OHNE_ANTWORT = 0x00;
    const CMD_ANTWORT_MOEGLICH = 0x01;
    const CMD_ANTWORT_PFLICHT = 0x02;
    const ACK_OHNE_ANTWORT = 0x20;    // Antwort-Paket (Bit 5 gesetzt)

    // Kennung der DJI-Demo und des PC-Skripts (tools/osmo_test.py). Nur noch für
    // die Tests: Die Uhr erzeugt ihre eigene Kennung einmal und speichert sie
    // (siehe Kamera.mc, ladeKennung).
    const DEMO_GERAETE_ID = 0x12345678;
    const DEMO_ADRESSE = [0x38, 0x34, 0x56, 0x78, 0x9A, 0xBC]b;

    // device_id im Aufnahme-Befehl (aus dem DJI-Code, an der Osmo 360 II getestet)
    const AUFNAHME_GERAETE_ID = 0x33FF0000;

    // Polynom 0xEDB88320 als 32-Bit-Zahl mit Vorzeichen geschrieben
    // (Monkey C rechnet mit 32-Bit-Zahlen mit Vorzeichen).
    const CRC32_POLYNOM = -306674912;

    // CRC-16 über «anzahl» Bytes ab «start». Startwert 0x3AA3, Polynom 0xA001.
    function crc16(daten as ByteArray, start as Number, anzahl as Number) as Number {
        var crc = 0x3AA3;
        for (var i = start; i < start + anzahl; i++) {
            crc ^= daten[i];
            for (var j = 0; j < 8; j++) {
                if ((crc & 1) != 0) {
                    crc = (crc >> 1) ^ 0xA001;
                } else {
                    crc = crc >> 1;
                }
            }
        }
        return crc & 0xFFFF;
    }

    // CRC-32 über «anzahl» Bytes ab «start». Startwert 0x3AA3, Polynom 0xEDB88320,
    // keine Umkehrung am Schluss. Das Ergebnis ist eine 32-Bit-Zahl mit Vorzeichen.
    function crc32(daten as ByteArray, start as Number, anzahl as Number) as Number {
        var crc = 0x3AA3;
        for (var i = start; i < start + anzahl; i++) {
            crc ^= daten[i];
            for (var j = 0; j < 8; j++) {
                // «>> 1» behält bei negativen Zahlen das Vorzeichen, darum das
                // oberste Bit danach löschen (& 0x7FFFFFFF).
                if ((crc & 1) != 0) {
                    crc = ((crc >> 1) & 0x7FFFFFFF) ^ CRC32_POLYNOM;
                } else {
                    crc = (crc >> 1) & 0x7FFFFFFF;
                }
            }
        }
        return crc;
    }

    // Liest eine 32-Bit-Zahl (kleinstes Byte zuerst) aus «daten» an Stelle «pos».
    function lies32(daten as ByteArray, pos as Number) as Number {
        return daten[pos] | (daten[pos + 1] << 8) | (daten[pos + 2] << 16) | (daten[pos + 3] << 24);
    }

    // Baut ein vollständiges Paket.
    //   0      SOF = 0xAA
    //   1-2    Gesamtlänge (Bits 9-0), Version 0
    //   3      CmdType
    //   4      ENC = 0, 5-7 reserviert = 0
    //   8-9    SEQ (Laufnummer)
    //   10-11  CRC-16 über Bytes 0-9
    //   12     CmdSet, 13 CmdID, 14.. Nutzdaten
    //   Ende   CRC-32 über alles davor
    function paket(cmdSet as Number, cmdId as Number, cmdTyp as Number,
                   nutzdaten as ByteArray, seq as Number) as ByteArray {
        var n = nutzdaten.size();
        var laenge = 14 + n + 4;
        var p = new [laenge]b;
        p[0] = SOF;
        p[1] = laenge & 0xFF;
        p[2] = (laenge >> 8) & 0x03;
        p[3] = cmdTyp & 0xFF;
        // p[4] bis p[7] bleiben 0
        p[8] = seq & 0xFF;
        p[9] = (seq >> 8) & 0xFF;
        var c16 = crc16(p, 0, 10);
        p[10] = c16 & 0xFF;
        p[11] = (c16 >> 8) & 0xFF;
        p[12] = cmdSet & 0xFF;
        p[13] = cmdId & 0xFF;
        for (var i = 0; i < n; i++) {
            p[14 + i] = nutzdaten[i];
        }
        var c32 = crc32(p, 0, laenge - 4);
        p[laenge - 4] = c32 & 0xFF;
        p[laenge - 3] = (c32 >> 8) & 0xFF;
        p[laenge - 2] = (c32 >> 16) & 0xFF;
        p[laenge - 1] = (c32 >> 24) & 0xFF;
        return p;
    }

    // Verbindungsanfrage 0x0019, 33 Bytes.
    // pruefModus 1 = Kamera zeigt bei unbekannter Fernsteuerung den Code.
    // pruefModus 0 = Kamera schaut nach, ob sie uns kennt.
    // geraeteId und adresse (6 Bytes) sind unsere eigene Kennung.
    function nutzdatenVerbinden(geraeteId as Number, adresse as ByteArray,
            pruefModus as Number, pruefCode as Number) as ByteArray {
        var n = new [33]b;
        n[0] = geraeteId & 0xFF;
        n[1] = (geraeteId >> 8) & 0xFF;
        n[2] = (geraeteId >> 16) & 0xFF;
        n[3] = (geraeteId >> 24) & 0xFF;
        n[4] = 6;                       // Länge der Adresse
        for (var i = 0; i < 6; i++) {
            n[5 + i] = adresse[i];
        }
        // 11-20 Rest der Adresse = 0, 21-24 fw_version = 0, 25 conidx = 0
        n[26] = pruefModus & 0xFF;
        n[27] = pruefCode & 0xFF;
        n[28] = (pruefCode >> 8) & 0xFF;
        // 29-32 reserviert = 0
        return n;
    }

    // Antwort auf die Verbindungsanfrage der Kamera, 9 Bytes (ret_code 0 = OK).
    function nutzdatenVerbindenAntwort(geraeteId as Number) as ByteArray {
        var n = new [9]b;
        n[0] = geraeteId & 0xFF;
        n[1] = (geraeteId >> 8) & 0xFF;
        n[2] = (geraeteId >> 16) & 0xFF;
        n[3] = (geraeteId >> 24) & 0xFF;
        return n;
    }

    // Aufnahme steuern 0x1D03, 9 Bytes. record_ctrl: 0 = starten, 1 = stoppen.
    function nutzdatenAufnahme(start as Boolean) as ByteArray {
        var n = new [9]b;
        n.encodeNumber(AUFNAHME_GERAETE_ID, Lang.NUMBER_FORMAT_UINT32,
            { :offset => 0, :endianness => Lang.ENDIAN_LITTLE });
        n[4] = start ? 0 : 1;
        return n;
    }

    // Kamerastatus abonnieren 0x1D05, 6 Bytes.
    // modus: 1 = einmal melden, 3 = regelmässig + bei Änderung. Frequenz fest 20 (= 2 Hz).
    function nutzdatenStatusAbo(modus as Number) as ByteArray {
        var n = new [6]b;
        n[0] = modus & 0xFF;
        n[1] = 20;
        return n;
    }

    // GPS-Daten 0x0017, 48 Bytes.
    //   Datum  jahr*10000 + monat*100 + tag
    //   Zeit   (stundeUtc + 8)*10000 + minute*100 + sekunde   (+8 wie im DJI-Code)
    //   Länge/Breite  Grad * 10^7,  Höhe in mm,  Tempo in cm/s (Nord, Ost, abwärts)
    //   Genauigkeit fest 1000 mm / 1000 mm / 10 cm/s (DJI-Standardwerte)
    function nutzdatenGps(jahr as Number, monat as Number, tag as Number,
                          stundeUtc as Number, minute as Number, sekunde as Number,
                          breiteGrad as Double, laengeGrad as Double, hoeheM as Float,
                          tempoNordMs as Float, tempoOstMs as Float,
                          satelliten as Number) as ByteArray {
        var n = new [48]b;
        var le = Lang.ENDIAN_LITTLE;
        var s32 = Lang.NUMBER_FORMAT_SINT32;
        var u32 = Lang.NUMBER_FORMAT_UINT32;
        var fl = Lang.NUMBER_FORMAT_FLOAT;
        n.encodeNumber(jahr * 10000 + monat * 100 + tag, s32, { :offset => 0, :endianness => le });
        n.encodeNumber((stundeUtc + 8) * 10000 + minute * 100 + sekunde, s32, { :offset => 4, :endianness => le });
        n.encodeNumber((laengeGrad * 10000000.0d).toNumber(), s32, { :offset => 8, :endianness => le });
        n.encodeNumber((breiteGrad * 10000000.0d).toNumber(), s32, { :offset => 12, :endianness => le });
        n.encodeNumber((hoeheM * 1000.0).toNumber(), s32, { :offset => 16, :endianness => le });
        n.encodeNumber(tempoNordMs * 100.0, fl, { :offset => 20, :endianness => le });
        n.encodeNumber(tempoOstMs * 100.0, fl, { :offset => 24, :endianness => le });
        // 28-31 Sinkgeschwindigkeit bleibt 0 (wie im PC-Test)
        n.encodeNumber(1000, u32, { :offset => 32, :endianness => le });
        n.encodeNumber(1000, u32, { :offset => 36, :endianness => le });
        n.encodeNumber(10, u32, { :offset => 40, :endianness => le });
        n.encodeNumber(satelliten, u32, { :offset => 44, :endianness => le });
        return n;
    }
}
