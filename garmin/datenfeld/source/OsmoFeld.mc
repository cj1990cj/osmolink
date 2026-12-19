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

    // Warnung «Kamera nimmt nicht auf»
    hidden var mAktiv = false;         // läuft die Aktivität?
    hidden var mOhneRecSeit = null;    // seit wann läuft die Aktivität ohne Aufnahme
    hidden var mWarnung = false;
    hidden var mAlarmFaellig = false;
    hidden var mLetzterAlarm = 0;

    function initialize(kamera) {
        DataField.initialize();
        mKamera = kamera;
    }

    // ------------------------------------------------------------------
    // Jede Sekunde
    // ------------------------------------------------------------------

    function compute(info) {
        // Aufnahme läuft, solange die Aktivität läuft oder pausiert ist.
        // Erst bei «Stopp» wird die Aufnahme beendet.
        var ts = info.timerState;
        mAktiv = (ts != null && (ts == Activity.TIMER_STATE_ON || ts == Activity.TIMER_STATE_PAUSED));
        mKamera.setzeSoll(mAktiv);
        mKamera.tick();

        mGpsOk = false;
        if (mKamera.istBereit()) {
            var gps = gpsNutzdaten(info);
            if (gps != null) {
                mGpsOk = true;
                mKamera.sendeGps(gps);
            }
        }
        warnungPruefen();
    }

    // Die Ereignisse der Aktivität lösen sofort eine Prüfung aus (nicht erst
    // beim nächsten compute). Der Zustand selbst kommt aus info.timerState.
    function onTimerStart() {
        mKamera.setzeSoll(true);
        mKamera.tick();
    }

    function onTimerStop() {
        mKamera.setzeSoll(false);
        mKamera.tick();
    }

    function onTimerReset() {
        mKamera.setzeSoll(false);
        mKamera.tick();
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
        if (mAktiv && rec != true) {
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
            if (rec == true && !mGpsOk) {
                zeile2 = zeile2 + "  kein GPS";
            }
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

        // Warnung: Aktivität läuft, Kamera nimmt nicht auf.
        // Nicht während der Anmeldung: dort muss der Code lesbar bleiben.
        if (mWarnung && zustand != Z_ANMELDUNG) {
            hintergrund = Graphics.COLOR_RED;
            schrift = Graphics.COLOR_WHITE;
            // Zustand und Einzelheit bleiben lesbar (wichtig für die Fehlersuche)
            zeile2 = (zeile2.length() > 0) ? (zeile1 + ": " + zeile2) : zeile1;
            zeile1 = "KEINE AUFNAHME";
            punkt = false;
        }

        dc.setColor(schrift, hintergrund);
        dc.clear();

        // Grösste Schrift wählen, bei der beide Zeilen ins Feld passen.
        // 80 % der Breite nutzen, damit auf der runden Uhr nichts abgeschnitten wird.
        var schriften = [Graphics.FONT_LARGE, Graphics.FONT_MEDIUM, Graphics.FONT_SMALL,
                         Graphics.FONT_TINY, Graphics.FONT_XTINY];
        var font = Graphics.FONT_XTINY;
        var zeilen = (zeile2.length() > 0) ? 2 : 1;
        for (var i = 0; i < schriften.size(); i++) {
            var fh = dc.getFontHeight(schriften[i]);
            var breiter = dc.getTextWidthInPixels(zeile1, schriften[i]) + (punkt ? fh : 0);
            var b2 = dc.getTextWidthInPixels(zeile2, schriften[i]);
            if (b2 > breiter) {
                breiter = b2;
            }
            if (breiter <= b * 0.8 && fh * zeilen <= h * 0.95) {
                font = schriften[i];
                break;
            }
        }
        var fh = dc.getFontHeight(font);
        var y1 = (zeilen == 2) ? (h / 2 - fh / 2) : (h / 2);
        var mitte = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;

        if (punkt) {
            // Roter Punkt links neben dem Text
            var tb = dc.getTextWidthInPixels(zeile1, font);
            var r = fh / 4;
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(b / 2 - tb / 2 - r, y1, r);
            dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
            dc.drawText(b / 2 + r, y1, font, zeile1, mitte);
        } else {
            dc.setColor(schrift, Graphics.COLOR_TRANSPARENT);
            dc.drawText(b / 2, y1, font, zeile1, mitte);
        }
        if (zeilen == 2) {
            dc.drawText(b / 2, h / 2 + fh / 2, font, zeile2, mitte);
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
}
