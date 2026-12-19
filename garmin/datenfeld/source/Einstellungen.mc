// ============================================================================
// Einstellungen.mc – Einstellungen des Datenfelds, direkt auf dem Gerät.
//
// Vier Zeilen. Ein Druck auf eine Zeile schaltet zum nächsten Wert weiter.
// Die Werte liegen in den «Properties» der App (auch über die Connect-IQ-App
// änderbar, sobald das Feld aus dem Store kommt).
// ============================================================================

import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

const MODUS_AKTIVITAET = 0;     // Aufnahme läuft mit der Aktivität
const MODUS_TEMPO = 1;          // Aufnahme startet/stoppt nach Tempo
const MODUS_NUR_VERBINDEN = 2;  // nur verbinden und GPS senden

module Einstellung {

    const START_WERTE = [5, 8, 10, 15, 20, 30] as Array<Number>;
    const STOPP_WERTE = [30, 60, 120, 300] as Array<Number>;

    function lies(name as String, standard as Number) as Number {
        try {
            var w = Application.Properties.getValue(name);
            if (w instanceof Number) {
                return w;
            }
        } catch (e) {
        }
        return standard;
    }

    function schreibe(name as String, wert as Number) as Void {
        try {
            Application.Properties.setValue(name, wert);
        } catch (e) {
        }
    }

    function modus() as Number {
        var m = lies("modus", MODUS_NUR_VERBINDEN);
        return (m < 0 || m > 2) ? MODUS_NUR_VERBINDEN : m;
    }

    function startKmh() as Number {
        return lies("startKmh", 8);
    }

    function stoppSek() as Number {
        return lies("stoppSek", 60);
    }

    // Aufnahme beim Ende der Aktivität (Speichern/Verwerfen) stoppen?
    function stoppBeiEnde() as Boolean {
        return lies("stoppEnde", 0) == 1;
    }

    function modusText(m as Number) as String {
        if (m == MODUS_AKTIVITAET) {
            return "Mit Aktivität";
        } else if (m == MODUS_TEMPO) {
            return "Auto nach Tempo";
        }
        return "Nur verbinden (GPS)";
    }

    // Nächster Wert aus der Liste (nach dem letzten wieder der erste).
    function naechster(werte as Array<Number>, jetzt as Number) as Number {
        for (var i = 0; i < werte.size(); i++) {
            if (werte[i] > jetzt) {
                return werte[i];
            }
        }
        return werte[0];
    }
}

class EinstellMenu extends WatchUi.Menu2 {

    function initialize() {
        Menu2.initialize({ :title => "OsmoLink" });
        addItem(new WatchUi.MenuItem("Aufnahme", Einstellung.modusText(Einstellung.modus()), :modus, null));
        addItem(new WatchUi.MenuItem("Auto: Start ab", Einstellung.startKmh().format("%d") + " km/h", :start, null));
        addItem(new WatchUi.MenuItem("Auto: Stopp nach", Einstellung.stoppSek().format("%d") + " s Stillstand", :stopp, null));
        addItem(new WatchUi.MenuItem("Stopp bei Ende", Einstellung.stoppBeiEnde() ? "Ja" : "Nein", :ende, null));
    }
}

class EinstellDelegate extends WatchUi.Menu2InputDelegate {

    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(zeile) {
        var id = zeile.getId();
        if (id == :modus) {
            var m = (Einstellung.modus() + 1) % 3;
            Einstellung.schreibe("modus", m);
            zeile.setSubLabel(Einstellung.modusText(m));
        } else if (id == :start) {
            var s = Einstellung.naechster(Einstellung.START_WERTE, Einstellung.startKmh());
            Einstellung.schreibe("startKmh", s);
            zeile.setSubLabel(s.format("%d") + " km/h");
        } else if (id == :stopp) {
            var t = Einstellung.naechster(Einstellung.STOPP_WERTE, Einstellung.stoppSek());
            Einstellung.schreibe("stoppSek", t);
            zeile.setSubLabel(t.format("%d") + " s Stillstand");
        } else if (id == :ende) {
            var ja = !Einstellung.stoppBeiEnde();
            Einstellung.schreibe("stoppEnde", ja ? 1 : 0);
            zeile.setSubLabel(ja ? "Ja" : "Nein");
        }
        WatchUi.requestUpdate();
    }
}
