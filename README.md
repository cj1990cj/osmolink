# OsmoLink

A Garmin Connect IQ data field that controls a **DJI Osmo 360 II** camera over
Bluetooth Low Energy. It starts and stops recording, shows the camera status
(recording time, battery) and sends GPS data from the watch to the camera.

Tested on a **Garmin Fenix 8**.

> **Unofficial project.** OsmoLink is not affiliated with, endorsed by or
> supported by DJI or Garmin. All product names are trademarks of their owners.
> Use at your own risk.

## Screenshots

<!-- Add photos of the real devices here. -->

| Fenix 8 (simulator) | Edge 1050 (simulator) |
|---|---|
| ![Fenix 8, one field](docs/garmin-fenix-1feld.png) | ![Edge 1050, one field](docs/garmin-edge-1feld.png) |

## Features

- Start and stop recording, in one of three modes (set in the Connect IQ settings):
  - together with the Garmin activity,
  - automatically by speed (start above a set speed, stop after standing still),
  - connect only (no automatic recording, GPS only).
- Status on the data field: connection, recording time, camera battery.
- Sends GPS position and speed to the camera.

## Devices

| Device | Status |
|---|---|
| Garmin Fenix 8 (43 mm, 47 mm, Pro 47 mm, Solar 47 mm, Solar 51 mm) | Builds for all. Tested on the Fenix 8 Solar 51 mm. |
| Garmin Edge 1050 | Builds and installs, but **does not connect yet** (see below). |
| DJI Osmo 360 II | The only camera tested. |

## Installation (sideload)

OsmoLink is not in the Connect IQ Store. You build it yourself and copy it to the device.

1. Install the [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/)
   (SDK Manager, SDK 9.3.1 or newer, plus the device files for your device).
2. Create your own developer key (RSA 4096 bit, DER format) and save it as
   `%USERPROFILE%\.osmolink\garmin_developer_key.der`. Never commit this key.
3. Build on Windows:
   ```
   garmin\bauen.bat fenix8solar51mm
   ```
   Use the device ID of your device from `garmin/datenfeld/manifest.xml`.
   The result is `garmin\bin\<device>\OSMOLINK.PRG`.
4. Connect the device by USB and copy `OSMOLINK.PRG` to the folder `GARMIN\APPS`.
   Do not rename the file.
5. Eject the device. Edit a data screen of an activity profile and choose the
   Connect IQ field **OsmoLink**. A large field (1 or 2 fields per screen) works best.
6. Switch the camera on. The first time, confirm the pairing code on the camera.

## Known limitations

- **Edge 1050 does not work yet.** The camera is found, but the connection never
  completes: after `pairDevice` the device gets no connection callback. This looks like
  a Garmin firmware bug that others have reported in the Garmin developer forum. The
  same code connects on the Fenix 8 within a few seconds. Details: `garmin/README.md`.
- Only the Osmo 360 II is tested. Other DJI cameras may or may not work.
- The app texts and most of the documentation are in German.
- The protocol knowledge comes from the public
  [DJI Osmo GPS Controller Demo](https://github.com/dji-sdk/Osmo-GPS-Controller-Demo)
  and from own tests. Things that are not confirmed are marked as assumptions
  («Annahme») in the docs.

## Repository layout

| Folder | Content |
|---|---|
| `garmin/` | The Connect IQ data field (Monkey C) and the build script |
| `tools/` | Python scripts to test the protocol from a PC |
| `docs/` | Protocol summary and development notes (German) |

## Credits

- [dji-sdk/Osmo-GPS-Controller-Demo](https://github.com/dji-sdk/Osmo-GPS-Controller-Demo) – protocol documentation and test packets.
- [H8361/garmin_connect_dji](https://github.com/H8361/garmin_connect_dji) – ideas for the Bluetooth handling on Garmin devices. No code was copied.

## License

[MIT](LICENSE) – Copyright (c) 2026 Christian Jud
