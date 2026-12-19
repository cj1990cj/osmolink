// ============================================================================
// OsmoLinkApp.mc – Einstieg des Datenfelds.
//
// Ein Datenfeld braucht eine AppBase-Klasse als Einstieg. Sie besitzt die
// Kamera-Verbindung und gibt das eigentliche Feld (OsmoFeld) zurück.
// ============================================================================

import Toybox.Application;
import Toybox.Lang;
import Toybox.WatchUi;

class OsmoLinkApp extends Application.AppBase {

    var mKamera;

    function initialize() {
        AppBase.initialize();
        mKamera = new Kamera();
    }

    // Wird aufgerufen, wenn das Datenfeld geladen wird (Aktivität geöffnet)
    function onStart(state) {
        mKamera.start();
    }

    function onStop(state) {
        mKamera.stopp();
    }

    function getInitialView() {
        return [new OsmoFeld(mKamera)];
    }
}
