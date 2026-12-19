// ============================================================================
// DjiTest.mc – Tests für DjiProtokoll.mc.
//
// Dieselben Vergleichspakete wie in tools/test_dji_protocol.py (aus der
// offiziellen DJI-Demo). Die Tests laufen nur im Simulator («Run Tests»)
// und sind in der fertigen App nicht enthalten.
// ============================================================================

import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.Test;

// Hilfsfunktionen. Sie stehen in einem eigenen Modul mit (:test): So sind sie
// nur im Test-Bau enthalten und gelten selbst nicht als Test.
(:test)
module TestHilfe {
    // Wandelt einen Hex-Text ("AA1B00...") in Bytes um.
    function hexZuBytes(text as String) as ByteArray {
        return StringUtil.convertEncodedString(text, {
            :fromRepresentation => StringUtil.REPRESENTATION_STRING_HEX,
            :toRepresentation => StringUtil.REPRESENTATION_BYTE_ARRAY
        }) as ByteArray;
    }

    function gleich(a as ByteArray, b as ByteArray) as Boolean {
        if (a.size() != b.size()) {
            return false;
        }
        for (var i = 0; i < a.size(); i++) {
            if (a[i] != b[i]) {
                return false;
            }
        }
        return true;
    }
}

// Beispiel aus der DJI-Doku: Modus «Hyperlapse» (protocol_data_segment.md Zeile 165)
(:test)
function testPruefsummenDoku(logger as Test.Logger) as Boolean {
    var p = TestHilfe.hexZuBytes("AA1B000100000000050057EE1D04000033FF0A01473936F4FAE1D0");
    var c16 = Dji.crc16(p, 0, 10);
    var c32 = Dji.crc32(p, 0, p.size() - 4);
    logger.debug("crc16=" + c16.format("%04X") + " crc32=" + c32.format("%08X"));
    return c16 == 0xEE57 && c32 == Dji.lies32(p, p.size() - 4);
}

// Paket bauen: muss Byte für Byte dem Beispiel der DJI-Doku entsprechen
(:test)
function testPaketWieDoku(logger as Test.Logger) as Boolean {
    var soll = TestHilfe.hexZuBytes("AA1B000100000000050057EE1D04000033FF0A01473936F4FAE1D0");
    var nutz = TestHilfe.hexZuBytes("000033FF0A01473936");
    return TestHilfe.gleich(Dji.paket(0x1D, 0x04, Dji.CMD_ANTWORT_MOEGLICH, nutz, 5), soll);
}

// Verbindungsanfrage: erste Zeile aus connect_cmd_frame.txt der DJI-Demo
// (verify_mode 0, Code 0x1FFE). Unsere Funktion mit denselben Werten muss
// dasselbe Paket liefern.
(:test)
function testVerbindungsanfrage(logger as Test.Logger) as Boolean {
    var soll = TestHilfe.hexZuBytes("AA330002000000000100982F00197856341206383456789ABC0000000000000000"
        + "0000000000000000FE1F00000000796C667C");
    var p = Dji.paket(0x00, 0x19, Dji.CMD_ANTWORT_PFLICHT, Dji.nutzdatenVerbinden(Dji.DEMO_GERAETE_ID, Dji.DEMO_ADRESSE, 0, 0x1FFE), 1);
    return p.size() == 51 && TestHilfe.gleich(p, soll);
}

// GPS-Paket aus test/test_gps.c der DJI-Demo: Nutzdaten neu verpacken
(:test)
function testGpsPaket(logger as Test.Logger) as Boolean {
    var soll = TestHilfe.hexZuBytes("AA420000000000000300D2DD00174F0035018AA50200BCB2E943A34F750DB96D"
        + "0000DE5824418D9AC54100000000E8030000E80300000A0000000E00000063B5D131");
    var p = Dji.paket(0x00, 0x17, Dji.CMD_OHNE_ANTWORT, soll.slice(14, 62), 3);
    return p.size() == 66 && TestHilfe.gleich(p, soll);
}

// GPS-Nutzdaten: gleiche Werte wie in test_gps_hin_und_zurueck (Python)
(:test)
function testGpsNutzdaten(logger as Test.Logger) as Boolean {
    var n = Dji.nutzdatenGps(2026, 12, 19, 10, 30, 15, 47.3769d, 8.5417d, 410.0, 4.17, 0.0, 12);
    var le = { :offset => 0, :endianness => Lang.ENDIAN_LITTLE };
    var datum = n.decodeNumber(Lang.NUMBER_FORMAT_SINT32, le);
    var zeit = n.decodeNumber(Lang.NUMBER_FORMAT_SINT32, { :offset => 4, :endianness => Lang.ENDIAN_LITTLE });
    var laenge = n.decodeNumber(Lang.NUMBER_FORMAT_SINT32, { :offset => 8, :endianness => Lang.ENDIAN_LITTLE });
    var breite = n.decodeNumber(Lang.NUMBER_FORMAT_SINT32, { :offset => 12, :endianness => Lang.ENDIAN_LITTLE });
    var hoehe = n.decodeNumber(Lang.NUMBER_FORMAT_SINT32, { :offset => 16, :endianness => Lang.ENDIAN_LITTLE });
    logger.debug("datum=" + datum + " zeit=" + zeit + " breite=" + breite + " laenge=" + laenge);
    return n.size() == 48 && datum == 20261219 && zeit == 183015
        && (breite - 473769000).abs() <= 1 && (laenge - 85417000).abs() <= 1
        && hoehe == 410000;
}

// GPS-Nutzdaten Byte für Byte gleich wie das PC-Skript. Der Soll-Wert kommt aus
// tools/dji_protocol.py: nutzdaten_gps(2026,12,19,10,30,15,47.5,8.5,410.0,4.0,2.5,0.0,satelliten=12)
(:test)
function testGpsWiePcSkript(logger as Test.Logger) as Boolean {
    var soll = TestHilfe.hexZuBytes("63293501E7CA020040FF1005C0EC4F1C904106000000C84300007A4300000000E8030000E80300000A0000000C000000");
    var n = Dji.nutzdatenGps(2026, 12, 19, 10, 30, 15, 47.5d, 8.5d, 410.0, 4.0, 2.5, 12);
    return TestHilfe.gleich(n, soll);
}

// Kleine Pakete
(:test)
function testKleinePakete(logger as Test.Logger) as Boolean {
    var start = Dji.nutzdatenAufnahme(true);
    var stopp = Dji.nutzdatenAufnahme(false);
    // Start-Paket mit SEQ 1 wie in docs/protokoll-zusammenfassung.md
    var soll = TestHilfe.hexZuBytes("AA1B0001000000000100552E1D030000FF330000000000273EC9A3");
    return start.size() == 9 && start[4] == 0 && stopp[4] == 1
        && TestHilfe.gleich(Dji.paket(0x1D, 0x03, Dji.CMD_ANTWORT_MOEGLICH, start, 1), soll)
        && TestHilfe.gleich(Dji.nutzdatenStatusAbo(3), TestHilfe.hexZuBytes("031400000000"));
}

// Modus «Automatisch nach Tempo»: Start ab 8 km/h, Stopp nach 60 s unter 3 km/h
(:test)
function testAutoTempo(logger as Test.Logger) as Boolean {
    var a = new AutoTempo();
    var ok = true;
    ok = ok && !a.schritt(0.0, 0, 8, 60);          // steht: keine Aufnahme
    ok = ok && !a.schritt(7.9, 1000, 8, 60);       // knapp darunter
    ok = ok && a.schritt(8.0, 2000, 8, 60);        // Schwelle erreicht: Start
    ok = ok && a.schritt(5.0, 3000, 8, 60);        // langsamer, aber kein Stillstand
    ok = ok && a.schritt(1.0, 10000, 8, 60);       // Stillstand beginnt
    ok = ok && a.schritt(1.0, 69000, 8, 60);       // 59 s: läuft noch
    ok = ok && a.schritt(4.0, 69500, 8, 60);       // kurz bewegt: Zähler beginnt neu
    ok = ok && a.schritt(0.0, 70000, 8, 60);
    ok = ok && a.schritt(0.0, 129000, 8, 60);      // 59 s seit 70000
    ok = ok && !a.schritt(0.0, 130000, 8, 60);     // 60 s: Stopp
    ok = ok && !a.schritt(5.0, 131000, 8, 60);     // unter der Start-Schwelle
    ok = ok && a.schritt(12.0, 132000, 8, 60);     // wieder Start
    // Pause der Aktivität: Die Stillstand-Uhr beginnt danach neu
    ok = ok && a.schritt(0.0, 133000, 8, 60);      // Stillstand beginnt
    a.anhalten();                                  // 10 Minuten Pause
    ok = ok && a.schritt(0.0, 733000, 8, 60);      // läuft weiter, Uhr beginnt neu
    ok = ok && a.schritt(0.0, 792000, 8, 60);      // 59 s
    ok = ok && !a.schritt(0.0, 793000, 8, 60);     // 60 s: Stopp
    ok = ok && a.schritt(12.0, 794000, 8, 60);
    a.zuruecksetzen();
    ok = ok && !a.schritt(5.0, 795000, 8, 60);
    return ok;
}
