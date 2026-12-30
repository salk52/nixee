# Nixee

Nixee turns an Android photo frame into a calm, remote-controlled viewer for your own [Immich](https://immich.app) photo library. It is written in Flutter and built for the **Nixplay W10F**, a 10" frame with a 1280×800 screen, about 480 MB of memory and an infrared remote.

Photos come straight from your Immich server over your own network. There is no Nixee account and no cloud service in between.

## Features

**Slideshow**

- Plays all photos, favorites, an album, Google Photos, or Immich and Google Photos together
- Shows every photo once before any repeats, and picks up where it left off after a restart
- Smart framing: fills the screen when the photo's shape fits, otherwise shows the whole photo over a soft backdrop
- Optional slow pan and zoom with three strengths
- Clock, capture date and place over the photo, in a choice of eight templates and ten extra fonts
- Live preview for choosing a font, template and text size on one of your own photos

**Library**

- Home screen with memories from this day, recent photos, albums, people and favorites
- Photo and video viewer with camera details
- Add to favorites, add to an album, hide (archive) or delete (move to the Immich trash) from the remote

**Frame**

- Can be the frame's home app, so it starts when the frame is switched on
- Screensaver, on hours, brightness, and sleep when nobody is around (uses the frame's motion sensor)
- Storage and library statistics
- A way to open the other apps on the frame

**Google Photos (optional)**

- Pick photos on your phone by scanning a QR code; the frame keeps its own copies
- Photos only: videos are skipped, and Google does not provide locations

## Slideshow templates

| Template | Look |
| --- | --- |
| Corner clock (default) | Clock top right, large date and place bottom left |
| Classic | Date and place bottom left, clock bottom right |
| Postcard | Place as the headline, a thin line, then the date |
| Postcard 02 | Place as the headline with the date below, no line |
| Calendar | Oversized day number beside month, year and place |
| Big clock | Large centered clock, photo details at the bottom |
| Thin line | Date, place and time on one row |
| Midnight | Condensed capitals over a typewriter line, bottom right |

The font can be left as the template's own or changed to Playfair Display, Cormorant Garamond, Cinzel, Josefin Sans, Poiret One, Bebas Neue, Space Grotesk, Space Mono, Caveat or Pacifico. Text size goes from 70% to 150%.

## Remote control

| Button | During a slideshow | Elsewhere |
| --- | --- | --- |
| ◀ ▶ | Previous / next photo | Move, or change a setting |
| ▲ ▼ | Show the key hints | Move |
| OK | Pause / resume | Open or select |
| Slideshow | Photo menu | Start a slideshow |
| Settings | Settings | Settings on Home; photo options in the viewer |
| Back | Leave the slideshow | Go back |
| Power | Sleep / wake | Sleep / wake |

The W10F remote sends F1 (Power), F2 (Slideshow) and F4 (Settings). For a different remote, change the `Keys` class in `lib/theme.dart`.

## Requirements

- An Immich server the frame can reach
- An Android 7.0 (API 24) or newer device with a remote or a keyboard
- To build: the Flutter SDK (developed with 3.50) with the Android toolchain, and `adb`

Nixee is developed and tested on the Nixplay W10F only. Other devices may work, but the motion sensor and full screen-off are specific to that frame.

## Build and install

```bash
flutter pub get
flutter build apk --release --target-platform android-arm
adb connect <frame-ip>:5555
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

`android-arm` is the right target for the W10F's 32-bit processor. Leave out `--target-platform` to build for other devices.

Release builds are signed with your local Android debug key. Set up your own signing key in `android/app/build.gradle.kts` before sharing an APK.

## Connect to Immich

1. Open Nixee on the frame. It shows a QR code and an address.
2. Scan the code with a phone on the same network.
3. Enter your Immich address and an API key, or your email and password.

To create a key in Immich, go to **Account settings → API keys**. It needs to be allowed to read your library, and to make changes if you want to use favorites, albums, hide and delete from the frame.

Place names come from Immich. If they are missing, check that reverse geocoding is enabled on the server.

## Connect Google Photos (optional)

Google does not allow Photos sign-in on this kind of device, so you sign in once on a computer.

1. In Google Cloud, create a project, enable the **Google Photos Picker API** and create an OAuth client of type **Desktop app**.
2. On the frame, open **Settings → Google Photos**. It shows its address and waits.
3. On the computer, with PowerShell 7, run:

   ```powershell
   pwsh -File tools/connect-google.ps1 -Frame <frame-ip>
   ```

The script asks for the client ID and secret, or reads them from `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET`.

## Sleep and screen-off

Nixee dims the screen to black when it sleeps. Turning the backlight off completely needs a root helper on the frame that reads `sleep` and `wake` commands from `/dev/lumen_ctl`. **That helper is not part of this repository.** Without it, the screen goes black but may still glow faintly.

The motion sensor is read from `/dev/motion0`. If there is no such sensor, the motion settings are hidden.

## Privacy and security

- Logins are entered on the frame's own setup page and stored in the app's private data on the frame. They are not in this repository.
- The setup pages use plain HTTP on your local network. Set up the frame on a network you trust.
- Plain HTTP connections to Immich are allowed, because many home servers use them. Use HTTPS if your server is reached over the internet.
- Never commit app backups or preference dumps from the frame: they contain your login.

## Development

```bash
flutter analyze
flutter test
```

| Path | What it does |
| --- | --- |
| `lib/main.dart` | Startup, global keys, screensaver |
| `lib/app_state.dart` | Settings, sleep, on hours, motion sensor |
| `lib/api.dart` | Immich client and photo model |
| `lib/feed.dart` | Paging and the no-repeat shuffle |
| `lib/slideshow.dart` | Slideshow playback and framing |
| `lib/slide_overlay.dart` | Clock, date and place templates |
| `lib/style_preview.dart` | Font, template and size preview |
| `lib/home.dart`, `lib/browse.dart`, `lib/viewer.dart` | Home, grids and the viewer |
| `lib/settings.dart` | Settings screen |
| `lib/pairing.dart` | First-time setup page |
| `lib/google.dart`, `lib/google_screen.dart` | Google Photos import |
| `android/.../MainActivity.kt` | Brightness, sleep, motion sensor, app list |

To add a template, add it to `SlideTemplate` in `lib/app_state.dart` and give it a layout in `lib/slide_overlay.dart`. The tests then check it with every font, in portrait and landscape.

## Fonts

The bundled fonts come from Google Fonts and are used under the SIL Open Font License. License texts are next to the font files in `assets/fonts`.

## Support

If you enjoy Nixee, you can [buy me a coffee](https://buymeacoffee.com/salky). ☕

## License

Nixee is released under the [MIT License](LICENSE). The bundled fonts keep their own license, described above.

## Disclaimer

Nixee is an independent project. It is not affiliated with or endorsed by Nixplay, Immich or Google.
