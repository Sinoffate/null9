# Patch notes for after 0.5.0

What is built for the releases after 0.5.0, in the words that people will read in the app. Each
pull request adds its lines here, under a heading for its group of features. `app/CHANGELOG.md`
takes them over with the release that they come out in. Until then, the app shows none of it
without the switch "Try what comes after 0.5.0", which
[only test versions have](step-5-social.md#keeping-it-out-of-040).

## Make it yours

- **Settings for each game:** give a game its own talk key, its own way to open your microphone, and
  its own volumes. Null9 switches when the game starts, and back when it ends. Turn it on under
  "Games" in the settings, on Windows and Linux. If a switch would let your voice open the
  microphone, you are muted first and Null9 says why. On Linux with Wayland, only volumes switch.
