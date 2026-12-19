// ============================================================================
// OsmoFeld.mc – das sichtbare Datenfeld.
//
// compute() wird von Garmin 1 Mal pro Sekunde aufgerufen. Dort:
//   - der Kamera sagen, ob sie aufnehmen soll (Aktivität läuft?),
//   - die Kamera-Logik weiterlaufen lassen (tick),
//   - ein GPS-Paket bauen und senden.
// onUpdate() zeichnet zwei Zeilen: Zustand bzw. «REC mm:ss» und «Akku xx %».
// ============================================================================

import Toybox.Activity;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Position;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.WatchUi;

class OsmoFeld extends WatchUi.DataField {

    hidden var mKamera;

    // GPS
    hidden var mGpsOk = false;
    hidden var mLetzteBreite = null;   // letzte Position, um die Fahrtrichtung zu berechnen
    hidden var mLetzteLaenge = null;
    hidden var mKurs = null;           // Fahrtrichtung in Bogenmass (0 = Norden)
    hidden var mGpsGesendet = 0;       // GPS-Pakete an die Kamera seit dem Laden des Felds
    hidden var mGpsZuletzt = null;     // wann war das GPS zuletzt gültig
    hidden var mGpsLueckeGemeldet = false;
    hidden var mGpsLogZeit = -30000;

    // Warnung «Kamera nimmt nicht auf»
    hidden var mAktiv = false;         // läuft die Aktivität?
    hidden var mOhneRecSeit = null;    // seit wann läuft die Aktivität ohne Aufnahme
    hidden var mWarnung = false;
    hidden var mAlarmFaellig = false;
    hidden var mLetzterAlarm = 0;

    // Warnung «Verbindung weg»: Die Kamera war verbunden und ist es während
    // der Aktivität nicht mehr (in jedem Modus).
    hidden var mWarBereit = false;
    hidden var mWegSeit = null;
    hidden var mWarnWeg = false;

    // Ab dieser Breite und Höhe (Bildpunkte) gilt das Feld als gross.
    // Fenix 8 Solar 51 mm: 280 x 280 (immer klein). Edge 1050: 480 x 800.
    const GROSS_AB = 300;

    // Aufnahme-Modus (siehe Einstellungen.mc)
    hidden var mModus = MODUS_NUR_VERBINDEN;
    hidden var mAuto;                  // Rechnung für «Automatisch nach Tempo»
    hidden var mRecVorher = null;      // letzter bekannter Stand, für die Vibration
    hidden var mSitzung = false;       // Aktivität gestartet und noch nicht beendet (Pause zählt dazu)
    hidden var mHinweisBis = 0;        // so lange «Aufnahme läuft weiter» zeigen

    function initialize(kamera) {
        DataField.initialize();
        mKamera = kamera;
        mAuto = new AutoTempo();
    }

    // ------------------------------------------------------------------
    // Jede Sekunde
    // ------------------------------------------------------------------

    function compute(info) {
        // Eine Pause (Timer gestoppt oder Auto-Pause) beendet die Aufnahme nie.
        // Die Aktivität ist erst zu Ende, wenn der Timer «aus» ist
        // (gespeichert oder verworfen).
        var ts = info.timerState;
        mAktiv = (ts != null && (ts == Activity.TIMER_STATE_ON || ts == Activity.TIMER_STATE_PAUSED));
        mModus = Einstellung.modus();
        if (ts != null && ts != Activity.TIMER_STATE_OFF) {
            mSitzung = true;
        } else if (mSitzung) {
            aktivitaetEnde();
        }
        if (mModus == MODUS_NUR_VERBINDEN) {
            // Das Feld steuert die Aufnahme nie, weder Start noch Stopp.
            mKamera.loslassen();
        } else if (mSitzung) {
            if (mModus == MODUS_AKTIVITAET) {
                mKamera.setzeSoll(true);
            } else if (ts == Activity.TIMER_STATE_ON) {
                var kmh = (info.currentSpeed != null) ? info.currentSpeed * 3.6 : 0.0;
                mKamera.setzeSoll(mAuto.schritt(kmh, System.getTimer(),
                    Einstellung.startKmh(), Einstellung.stoppSek()));
            } else {
                // Pause: Die Rechnung nach Tempo ruht, die Aufnahme bleibt wie sie ist.
                mAuto.anhalten();
            }
        }
        mKamera.tick();
        vibrierenBeiWechsel();

        // GPS in jedem Modus senden, sobald die Kamera verbunden ist.
        mGpsOk = false;
        var gps = gpsNutzdaten(info);
        if (gps != null && mKamera.istBereit()) {
            mGpsOk = true;
            if (mKamera.sendeGps(gps)) {
                mGpsGesendet++;
            }
        }
        gpsProtokoll(info, gps);
        warnungPruefen();
    }

    // Die Ereignisse der Aktivität lösen sofort eine Prüfung aus (nicht erst
    // beim nächsten compute). Der Zustand selbst kommt aus info.timerState.
    function onTimerStart() {
        mSitzung = true;
        if (Einstellung.modus() == MODUS_AKTIVITAET) {
            mKamera.setzeSoll(true);
            mKamera.tick();
        }
    }

    // Pause: Die Aufnahme läuft in jedem Modus weiter. Nichts tun.
    function onTimerStop() {
        mKamera.log("Aktivitaet pausiert, Aufnahme bleibt unveraendert");
    }

    // Aktivität gespeichert oder verworfen.
    function onTimerReset() {
        aktivitaetEnde();
    }

    // Ende der Aktivität (nicht Pause). Die Aufnahme wird nur gestoppt, wenn
    // das eingestellt ist und das Feld die Aufnahme steuert. Läuft sie
    // weiter, gibt es einen Hinweis und eine Vibration.
    hidden function aktivitaetEnde() {
        if (!mSitzung) {
            return;
        }
        mSitzung = false;
        mAuto.zuruecksetzen();
        var stoppen = (Einstellung.modus() != MODUS_NUR_VERBINDEN) && Einstellung.stoppBeiEnde();
        var laeuft = (mKamera.nimmtAuf() == true);
        if (stoppen) {
            mKamera.stoppErzwingen();
        } else {
            mKamera.loslassen();
        }
        mKamera.log("Aktivitaet beendet: Aufnahme " + (laeuft ? "laeuft" : "laeuft nicht")
            + ", " + (stoppen ? "wird gestoppt" : "wird nicht gestoppt"));
        mKamera.tick();
        if (laeuft && !stoppen) {
            mHinweisBis = System.getTimer() + 15000;
            try {
                if (Attention has :vibrate) {
                    Attention.vibrate([new Attention.VibeProfile(100, 300),
                                       new Attention.VibeProfile(0, 150),
                                       new Attention.VibeProfile(100, 300)]);
                } else if (Attention has :playTone) {
                    Attention.playTone(Attention.TONE_ALERT_HI);
                }
            } catch (e) {
            }
            WatchUi.requestUpdate();
        }
    }

    // Kurze Vibration (Edge: Ton), wenn die Aufnahme startet oder stoppt.
    hidden function vibrierenBeiWechsel() {
        if (!mKamera.istBereit()) {
            return;
        }
        var rec = (mKamera.nimmtAuf() == true);
        if (mRecVorher != null && rec != mRecVorher) {
            try {
                if (Attention has :vibrate) {
                    Attention.vibrate([new Attention.VibeProfile(100, 250)]);
                } else if (Attention has :playTone) {
                    Attention.playTone(rec ? Attention.TONE_START : Attention.TONE_STOP);
                }
            } catch (e) {
            }
        }
        mRecVorher = rec;
    }

    // Log zum Prüfen des GPS: alle 30 s eine Zeile, dazu jede Lücke über 10 s.
    // «paket» sind die 48 Bytes Nutzdaten; am PC lesbar mit
    // tools/dji_protocol.py (Funktion gps_lesen).
    hidden function gpsProtokoll(info, gps) {
        var jetzt = System.getTimer();
        if (gps != null) {
            if (mGpsLueckeGemeldet) {
                mKamera.log("GPS wieder da nach " + ((jetzt - mGpsZuletzt) / 1000) + " s");
                mGpsLueckeGemeldet = false;
            }
            mGpsZuletzt = jetzt;
        } else if (mGpsZuletzt != null && !mGpsLueckeGemeldet && jetzt - mGpsZuletzt > 10000) {
            mKamera.log("GPS-Luecke: seit ueber 10 s keine gueltige Position");
            mGpsLueckeGemeldet = true;
        }
        if (jetzt - mGpsLogZeit < 30000) {
            return;
        }
        mGpsLogZeit = jetzt;
        var text = "GPS gueltig=" + ((gps != null) ? "ja" : "nein")
            + " guete=" + ((info.currentLocationAccuracy != null) ? info.currentLocationAccuracy : "?")
            + " (0-4, 4=gut) gesendet=" + mGpsGesendet
            + " schreibfehler=" + mKamera.schreibFehlerAnzahl()
            + " Kamera=" + (mKamera.istBereit() ? "verbunden" : "nicht verbunden");
        if (gps != null && info.currentLocation != null) {
            var grad = info.currentLocation.toDegrees() as Array<Double>;
            text = text + " pos=" + grad[0].format("%.5f") + "," + grad[1].format("%.5f")
                + " kmh=" + ((info.currentSpeed != null) ? (info.currentSpeed * 3.6).format("%.1f") : "?")
                + " hoehe=" + ((info.altitude != null) ? info.altitude.format("%.0f") : "?")
                + " paket=" + mKamera.hex(gps, 48);
        }
        mKamera.log(text);
    }

    // Baut die 48 Bytes GPS-Nutzdaten aus den Daten der Aktivität.
    // Gibt null zurück, wenn kein gültiges GPS vorhanden ist.
    hidden function gpsNutzdaten(info) {
        var ort = info.currentLocation;
        var guete = info.currentLocationAccuracy;
        if (ort == null || guete == null || guete < Position.QUALITY_POOR) {
            return null;
        }
        var grad = ort.toDegrees() as Array<Double>;
        var breite = grad[0].toDouble();
        var laenge = grad[1].toDouble();

        // Fahrtrichtung aus der Bewegung seit der letzten gemerkten Position.
        // Erst ab ca. 3 m Abstand neu berechnen (sonst zittert die Richtung).
        if (mLetzteBreite == null) {
            mLetzteBreite = breite;
            mLetzteLaenge = laenge;
        } else {
            var dNord = (breite - mLetzteBreite) * 111320.0;
            var dOst = (laenge - mLetzteLaenge) * 111320.0 * Math.cos(breite * Math.PI / 180.0);
            if (dNord * dNord + dOst * dOst > 9.0) {
                mKurs = Math.atan2(dOst, dNord);
                mLetzteBreite = breite;
                mLetzteLaenge = laenge;
            }
        }
        var kurs = mKurs;
        if (kurs == null) {
            // Noch keine Bewegung: Richtung vom Gerät nehmen, falls vorhanden
            kurs = (info.currentHeading != null) ? info.currentHeading : 0.0;
        }

        var tempo = (info.currentSpeed != null) ? info.currentSpeed.toFloat() : 0.0;
        var hoehe = (info.altitude != null) ? info.altitude.toFloat() : 0.0;
        var z = Gregorian.utcInfo(Time.now(), Time.FORMAT_SHORT);

        return Dji.nutzdatenGps(
            z.year, z.month, z.day, z.hour, z.min, z.sec,
            breite, laenge, hoehe,
            (tempo * Math.cos(kurs)).toFloat(),      // Anteil Richtung Norden
            (tempo * Math.sin(kurs)).toFloat(),      // Anteil Richtung Osten
            12);                                     // Satelliten: Garmin liefert die Zahl nicht
    }

    // Warnung, wenn die Aktivität läuft, die Kamera aber nicht aufnimmt
    // (keine Verbindung, Karte voll, Akku leer ...). 10 Sekunden Geduld,
    // weil der Start der Aufnahme 2-3 Sekunden braucht.
    hidden function warnungPruefen() {
        var jetzt = System.getTimer();
        var rec = mKamera.nimmtAuf();
        // Nur im Modus «Mit Aktivität»: In den anderen Modi ist es normal,
        // dass die Aktivität läuft und die Kamera nicht aufnimmt.
        if (mModus == MODUS_AKTIVITAET && mAktiv && rec != true) {
            if (mOhneRecSeit == null) {
                mOhneRecSeit = jetzt;
            }
            if (jetzt - mOhneRecSeit > 10000) {
                // Alarm beim ersten Mal und danach alle 60 Sekunden
                if (!mWarnung || jetzt - mLetzterAlarm > 60000) {
                    mAlarmFaellig = true;
                    mLetzterAlarm = jetzt;
                }
                mWarnung = true;
            }
        } else {
            mOhneRecSeit = null;
            mWarnung = false;
        }

        // Verbindung weg
        if (mKamera.istBereit()) {
            mWarBereit = true;
            mWegSeit = null;
            mWarnWeg = false;
        } else if (mAktiv && mWarBereit) {
            if (mWegSeit == null) {
                mWegSeit = jetzt;
            }
            if (jetzt - mWegSeit > 10000) {
                if (!mWarnWeg && !mWarnung) {
                    mAlarmFaellig = true;
                    mLetzterAlarm = jetzt;
                }
                mWarnWeg = true;
            }
        } else {
            mWegSeit = null;
            mWarnWeg = false;
        }
    }

    // ------------------------------------------------------------------
    // Anzeige
    // ------------------------------------------------------------------

    function onUpdate(dc) {
        var b = dc.getWidth();
        var h = dc.getHeight();
        var hintergrund = getBackgroundColor();
        var schrift = (hintergrund == Graphics.COLOR_BLACK) ? Graphics.COLOR_WHITE : Graphics.COLOR_BLACK;

        var zustand = mKamera.mZustand;
        var rec = mKamera.nimmtAuf();
        var zeile1;
        var zeile2 = "";
        var punkt = false;      // roter Punkt vor «REC»

        if (zustand == Z_BEREIT) {
            if (rec == true) {
                var s = mKamera.aufnahmeSekunden();
                zeile1 = "REC " + (s / 60).format("%d") + ":" + (s % 60).format("%02d");
                punkt = true;
            } else if (mKamera.mRecFehler) {
                zeile1 = "REC Fehler";
            } else {
                zeile1 = "Bereit";
            }
            var akku = mKamera.mAkku;
            zeile2 = "Akku " + ((akku != null) ? akku.format("%d") : "--") + " %";
        } else if (zustand == Z_ANMELDUNG) {
            // Eine bekannte Kamera nimmt nach ca. 3 s ohne Code an. Erst danach
            // die Aufforderung mit Countdown zeigen (die Kamera wartet ca. 20 s).
            if (mKamera.anmeldeSekunden() < 3) {
                zeile1 = "Anmeldung";
            } else {
                zeile1 = "An Kamera OK " + mKamera.anmeldeRestSekunden().format("%d") + "s";
                zeile2 = "Code " + mKamera.mCode.format("%04d");
            }
        } else if (zustand == Z_VERBINDE) {
            zeile1 = "Verbinde";
        } else if (zustand == Z_FEHLER) {
            zeile1 = "Fehler";
            zeile2 = mKamera.mFehlerText;
        } else {
            zeile1 = "Suche Kamera";
            zeile2 = mKamera.diagnose();
        }

        // Warnungen haben immer Vorrang und sind gross (rotes Feld).
        // Nicht während der Anmeldung: dort muss der Code lesbar bleiben.
        var warnung = (mWarnung || mWarnWeg) && zustand != Z_ANMELDUNG;
        if (warnung) {
            hintergrund = Graphics.COLOR_RED;
            schrift = Graphics.COLOR_WHITE;
            // Zustand und Einzelheit bleiben lesbar (wichtig für die Fehlersuche)
            zeile2 = (zeile2.length() > 0) ? (zeile1 + ": " + zeile2) : zeile1;
            zeile1 = mWarnWeg ? "KAMERA WEG" : "KEINE AUFNAHME";
            punkt = false;
        }

        // Hinweis nach dem Ende der Aktivität
        var hinweis = !warnung && System.getTimer() < mHinweisBis;
        if (hinweis) {
            zeile1 = "Aufnahme läuft weiter";
            zeile2 = "ohne GPS";
            punkt = false;
        }

        dc.setColor(schrift, hintergrund);
        dc.clear();
        var mitte = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        // Grosses Feld (z. B. Edge 1050 mit 1 oder 2 Feldern): zusätzliche Zeilen.
        // Die Auswahl richtet sich nach der Grösse des Felds, nicht nach dem Gerät.
        if (!warnung && !hinweis && zustand == Z_BEREIT && b >= GROSS_AB && h >= GROSS_AB) {
            var klein = Graphics.FONT_SMALL;
            var gross = Graphics.FONT_LARGE;
            var fhK = dc.getFontHeight(klein);
            var fhG = dc.getFontHeight(gross);
            var zeilen = [zeile2];
            var rest = mKamera.mRestSek;
            if (rest != null) {
                zeilen.add("Speicher " + (rest / 3600).format("%d") + ":" + ((rest % 3600) / 60).format("%02d") + " h");
            }
            zeilen.add("GPS an Kamera");
            zeilen.add(Einstellung.modusText(mModus));
            var abstand = fhK * 5 / 4;
            var y = (h - (fhG + zeilen.size() * abstand)) / 2 + fhG / 2;
            zeichneZeile1(dc, b, y, gross, zeile1, punkt, schrift);
            y += fhG / 2 + abstand / 2;
            for (var i = 0; i < zeilen.size(); i++) {
                dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
                var text = zeilen[i];
                if (text.equals("GPS an Kamera")) {
                    // Haken oder Kreuz selbst zeichnen (die Schrift hat die Zeichen nicht sicher)
                    var tb = dc.getTextWidthInPixels(text, klein);
                    var g = fhK / 2;
                    dc.drawText(b / 2 - g, y, klein, text, mitte);
                    zeichneMarke(dc, b / 2 + tb / 2, y, g, mGpsOk);
                } else {
                    dc.drawText(b / 2, y, klein, text, mitte);
                }
                y += abstand;
            }
        } else {
            // Kleines Feld: zwei Zeilen. Grösste Schrift wählen, bei der beide ins Feld passen.
            // 80 % der Breite nutzen, damit auf der runden Uhr nichts abgeschnitten wird.
            var schriften = [Graphics.FONT_LARGE, Graphics.FONT_MEDIUM, Graphics.FONT_SMALL,
                             Graphics.FONT_TINY, Graphics.FONT_XTINY];
            var font = Graphics.FONT_XTINY;
            var anzahl = (zeile2.length() > 0) ? 2 : 1;
            for (var i = 0; i < schriften.size(); i++) {
                var fhI = dc.getFontHeight(schriften[i]);
                var breiter = dc.getTextWidthInPixels(zeile1, schriften[i]) + (punkt ? fhI : 0);
                var b2 = dc.getTextWidthInPixels(zeile2, schriften[i]);
                if (b2 > breiter) {
                    breiter = b2;
                }
                if (breiter <= b * 0.8 && fhI * anzahl <= h * 0.95) {
                    font = schriften[i];
                    break;
                }
            }
            var fh = dc.getFontHeight(font);
            var y1 = (anzahl == 2) ? (h / 2 - fh / 2) : (h / 2);
            zeichneZeile1(dc, b, y1, font, zeile1, punkt, schrift);
            if (anzahl == 2) {
                dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
                dc.drawText(b / 2, h / 2 + fh / 2, font, zeile2, mitte);
            }
        }

        // Vibration / Ton, falls das Gerät es kann (Edge: nur Ton)
        if (mAlarmFaellig) {
            mAlarmFaellig = false;
            try {
                if (Attention has :vibrate) {
                    Attention.vibrate([new Attention.VibeProfile(100, 400),
                                       new Attention.VibeProfile(0, 200),
                                       new Attention.VibeProfile(100, 400)]);
                }
                if (Attention has :playTone) {
                    Attention.playTone(Attention.TONE_ALERT_HI);
                }
            } catch (e) {
            }
        }
    }

    // Erste Zeile, bei Aufnahme mit rotem Punkt links neben dem Text.
    hidden function zeichneZeile1(dc, b, y, font, text, punkt, schrift) {
        var mitte = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        if (punkt) {
            var tb = dc.getTextWidthInPixels(text, font);
            var r = dc.getFontHeight(font) / 4;
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(b / 2 - tb / 2 - r, y, r);
            dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
            dc.drawText(b / 2 + r, y, font, text, mitte);
        } else {
            dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
            dc.drawText(b / 2, y, font, text, mitte);
        }
    }

    // Grüner Haken (ok) oder rotes Kreuz, Grösse g, Mitte der Höhe bei y.
    hidden function zeichneMarke(dc, x, y, g, ok) {
        dc.setPenWidth(4);
        if (ok) {
            dc.setColor(Graphics.COLOR_DK_GREEN, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x, y, x + g / 3, y + g / 3);
            dc.drawLine(x + g / 3, y + g / 3, x + g, y - g / 2);
        } else {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x, y - g / 2, x + g, y + g / 2);
            dc.drawLine(x, y + g / 2, x + g, y - g / 2);
        }
        dc.setPenWidth(1);
    }
}
