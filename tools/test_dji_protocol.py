"""
Unit-Tests für dji_protocol.py.

Alle Vergleichspakete stammen unverändert aus der offiziellen DJI-Demo:
  - Modus-Wechsel:      docs/protocol_data_segment.md Zeile 165
  - GPS-Paket:          test/test_gps.c (erstes Paket)
  - Verbindungsanfrage: test/connect_cmd_frame_builder/connect_cmd_frame.txt (erste Zeile)

Start:  python -m unittest test_dji_protocol -v   (im Ordner tools)
"""

import struct
import unittest

import dji_protocol as dji

# Beispiel aus der DJI-Doku: Kamera in den Modus «Hyperlapse» schalten
DOKU_MODUS = bytes.fromhex("AA1B0001000000000500 57EE 1D04 000033FF 0A 01473936 F4FAE1D0")

# Erstes GPS-Testpaket aus test/test_gps.c
DOKU_GPS = bytes.fromhex(
    "AA420000000000000300D2DD00174F0035018AA50200BCB2E943A34F750DB96D"
    "0000DE5824418D9AC54100000000E8030000E80300000A0000000E00000063B5D131"
)

# Erste Verbindungsanfrage aus connect_cmd_frame.txt
DOKU_VERBINDEN = bytes.fromhex(
    "AA330002000000000100982F00197856341206383456789ABC0000000000000000"
    "0000000000000000FE1F00000000796C667C"
)


class TestPruefsummen(unittest.TestCase):
    def test_crc16_doku_beispiel(self):
        self.assertEqual(dji.crc16(DOKU_MODUS[:10]), 0xEE57)

    def test_crc32_doku_beispiel(self):
        self.assertEqual(dji.crc32(DOKU_MODUS[:-4]), 0xD0E1FAF4)

    def test_crc_gps_paket(self):
        self.assertEqual(dji.crc16(DOKU_GPS[:10]), 0xDDD2)
        self.assertEqual(dji.crc32(DOKU_GPS[:-4]), struct.unpack("<I", DOKU_GPS[-4:])[0])


class TestPaketBauen(unittest.TestCase):
    def test_modus_wechsel_wie_doku(self):
        nutzdaten = struct.pack("<IB4s", 0xFF330000, 0x0A, bytes.fromhex("01473936"))
        paket = dji.paket_bauen(0x1D, 0x04, dji.CMD_ANTWORT_MOEGLICH, nutzdaten, seq=5)
        self.assertEqual(paket, DOKU_MODUS)
        self.assertEqual(len(paket), 27)

    def test_verbindungsanfrage_wie_dji_datei(self):
        nutzdaten = dji.nutzdaten_verbinden(
            0x12345678, bytes.fromhex("383456789ABC"), pruef_modus=0, pruef_code=0x1FFE)
        self.assertEqual(len(nutzdaten), 33)
        paket = dji.paket_bauen(0x00, 0x19, dji.CMD_ANTWORT_PFLICHT, nutzdaten, seq=1)
        self.assertEqual(paket, DOKU_VERBINDEN)
        self.assertEqual(len(paket), 51)

    def test_gps_paket_groesse(self):
        nutzdaten = dji.nutzdaten_gps(2026, 12, 19, 10, 30, 0, 47.3769, 8.5417, 410.0, 4.17, 0.0, 0.0)
        self.assertEqual(len(nutzdaten), 48)
        paket = dji.paket_bauen(0x00, 0x17, dji.CMD_OHNE_ANTWORT, nutzdaten, seq=1)
        self.assertEqual(len(paket), 66)

    def test_gps_gleiche_bytes_wie_dji_paket(self):
        # Die Nutzdaten des DJI-Pakets unverändert neu verpacken:
        # Es muss exakt dasselbe Paket herauskommen.
        gelesen = dji.paket_lesen(DOKU_GPS)
        paket = dji.paket_bauen(0x00, 0x17, gelesen["cmd_typ"], gelesen["nutzdaten"], gelesen["seq"])
        self.assertEqual(paket, DOKU_GPS)

    def test_kleine_pakete(self):
        self.assertEqual(len(dji.nutzdaten_aufnahme(True)), 9)
        self.assertEqual(dji.nutzdaten_aufnahme(True)[4], 0)
        self.assertEqual(dji.nutzdaten_aufnahme(False)[4], 1)
        self.assertEqual(dji.nutzdaten_taste(1), bytes([1, 1, 0, 0]))
        self.assertEqual(dji.nutzdaten_status_abo(), bytes([3, 20, 0, 0, 0, 0]))
        self.assertEqual(len(dji.nutzdaten_verbinden_antwort(0x12345678)), 9)


class TestPaketLesen(unittest.TestCase):
    def test_gps_paket_lesen(self):
        p = dji.paket_lesen(DOKU_GPS)
        self.assertEqual((p["cmd_set"], p["cmd_id"]), dji.CMD_GPS)
        self.assertEqual(p["seq"], 3)
        self.assertFalse(p["ist_antwort"])
        gps = dji.gps_lesen(p["nutzdaten"])
        self.assertEqual(gps["datum"], 20250703)
        self.assertEqual(gps["satelliten"], 14)
        self.assertEqual(gps["genauigkeit_horizontal_mm"], 1000)
        # Position des DJI-Testpakets liegt in Shenzhen (ca. 22.5 N / 114 E)
        self.assertAlmostEqual(gps["breite_grad"], 22.577, places=2)
        self.assertAlmostEqual(gps["laenge_grad"], 113.94, places=2)

    def test_gps_hin_und_zurueck(self):
        n = dji.nutzdaten_gps(2026, 12, 19, 10, 30, 15, 47.3769, 8.5417, 410.0, 4.17, 0.0, 0.0)
        gps = dji.gps_lesen(n)
        self.assertEqual(gps["datum"], 20261219)
        self.assertEqual(gps["zeit"], 183015)          # 10 Uhr UTC + 8 = 18
        self.assertAlmostEqual(gps["breite_grad"], 47.3769, places=6)
        self.assertAlmostEqual(gps["laenge_grad"], 8.5417, places=6)
        self.assertAlmostEqual(gps["hoehe_m"], 410.0)
        self.assertAlmostEqual(gps["tempo_nord_cms"], 417.0, places=3)

    def test_fehler_erkennen(self):
        kaputt = bytearray(DOKU_GPS)
        kaputt[20] ^= 0xFF
        with self.assertRaises(dji.PaketFehler):
            dji.paket_lesen(bytes(kaputt))
        with self.assertRaises(dji.PaketFehler):
            dji.paket_lesen(DOKU_GPS[:-1])
        with self.assertRaises(dji.PaketFehler):
            dji.paket_lesen(b"\x55" + DOKU_GPS[1:])

    def test_verbindungsanfrage_lesen(self):
        v = dji.verbinden_lesen(dji.paket_lesen(DOKU_VERBINDEN)["nutzdaten"])
        self.assertEqual(v["geraete_id"], 0x12345678)
        self.assertEqual(v["mac"], bytes.fromhex("383456789ABC"))
        self.assertEqual(v["pruef_modus"], 0)
        self.assertEqual(v["pruef_code"], 0x1FFE)


class TestPaketSammler(unittest.TestCase):
    def test_paket_in_stuecken(self):
        s = dji.PaketSammler()
        self.assertEqual(s.fuettern(DOKU_GPS[:20]), [])
        self.assertEqual(s.fuettern(DOKU_GPS[20:40]), [])
        self.assertEqual(s.fuettern(DOKU_GPS[40:]), [DOKU_GPS])

    def test_zwei_pakete_und_fremde_bytes(self):
        s = dji.PaketSammler()
        fertig = s.fuettern(b"\x55\x01\x02" + DOKU_MODUS + DOKU_GPS)
        self.assertEqual(fertig, [DOKU_MODUS, DOKU_GPS])

    def test_fremdes_55_paket_mit_aa_darin(self):
        # Echtes 0x55-Paket der Osmo 360 II (Log 19.12.2026), 47 Bytes. Zum Test
        # wurde ein Byte durch 0xAA ersetzt, wie es im Log auch vorkam.
        fremd = bytearray.fromhex(
            "55 2F 04 63 05 25 28 17 00 0D 02 00 86 10 00 00 F3 FC FF FF 66 08 00 00"
            "00 00 00 00 54 01 00 58 00 00 00 00 00 00 20 00 00 00 00 00 01 ED 18")
        self.assertEqual(len(fremd), 47)
        fremd[16] = 0xAA
        s = dji.PaketSammler()
        strom = bytes(fremd) + DOKU_MODUS + bytes(fremd) + DOKU_GPS
        fertig = []
        for i in range(0, len(strom), 20):      # in 20-Byte-Stücken wie bei Garmin
            fertig += s.fuettern(strom[i:i + 20])
        self.assertEqual(fertig, [DOKU_MODUS, DOKU_GPS])

    def test_falsches_aa_wird_uebersprungen(self):
        s = dji.PaketSammler()
        self.assertEqual(s.fuettern(bytes.fromhex("AAF8FFFF6608") + DOKU_MODUS), [DOKU_MODUS])


if __name__ == "__main__":
    unittest.main()
