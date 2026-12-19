// ============================================================================
// AutoTempo.mc – Modus «Automatisch nach Tempo».
//
// Sagt, ob die Kamera aufnehmen soll: Start, sobald das Tempo die Schwelle
// erreicht. Stopp, wenn das Tempo eine Zeit lang unter 3 km/h liegt.
// Reine Rechnung ohne Garmin-Funktionen, darum im Simulator testbar.
// ============================================================================

import Toybox.Lang;

class AutoTempo {

    const STILLSTAND_KMH = 3.0;

    hidden var mAuf = false;            // soll aufgenommen werden?
    hidden var mLangsamSeit = null;     // seit wann unter 3 km/h (Millisekunden)

    function initialize() {
    }

    function zuruecksetzen() {
        mAuf = false;
        mLangsamSeit = null;
    }

    // Pause der Aktivität: Die Stillstand-Uhr beginnt danach neu.
    function anhalten() {
        mLangsamSeit = null;
    }

    // kmh: aktuelles Tempo. jetztMs: laufende Zeit in Millisekunden.
    // Gibt zurück, ob aufgenommen werden soll.
    function schritt(kmh, jetztMs, startKmh, stoppSek) {
        if (!mAuf) {
            if (kmh >= startKmh) {
                mAuf = true;
                mLangsamSeit = null;
            }
        } else if (kmh < STILLSTAND_KMH) {
            if (mLangsamSeit == null) {
                mLangsamSeit = jetztMs;
            } else if (jetztMs - mLangsamSeit >= stoppSek * 1000) {
                mAuf = false;
                mLangsamSeit = null;
            }
        } else {
            mLangsamSeit = null;
        }
        return mAuf;
    }
}
