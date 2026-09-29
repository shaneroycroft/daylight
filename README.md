# Daylight

Daylight is a macOS menu-bar app that shifts the screen’s color temperature through the day. It follows local sunrise and sunset, with separate daytime, sunset, and bedtime temperatures.

It is a menu-bar item only. There is no Dock icon.

## What it does

- Holds your daytime color after you wake, then eases toward the sunset color over the hour around sunset.
- Eases from sunset to bedtime over the next 90 minutes, holds that color overnight, and eases back to daytime in the hour before you wake.
- Looks up sunrise and sunset from a city search or from your current location. Location is used once, then stored.
- Remembers wake time, colors, place, and whether to start at login.
- Right-click the menu-bar icon to pause for an hour or quit. Quitting, pausing, and having no location all restore the display’s original color.

Color temperature runs from 1900 K to 6500 K in steps of 50 K. 6500 K is an unchanged screen. 1900 K is the warmest setting.

Presets are Recommended (6500 / 3400 / 1900), Halogen, Candlelight, and Ember. Anything else is saved as custom colors.

## Night Shift

Daylight and Night Shift write the same display color table, so whichever one runs last wins. Turn Night Shift off while Daylight is running. Daylight does not change the backlight, and it skips mirrored displays.

## Requirements

macOS 13 or later, and the Swift command-line tools.

## Build and install

```bash
scripts/build-app.sh
cp -R build/Daylight.app ~/Applications/
open ~/Applications/Daylight.app
```

The script builds a release binary, wraps it in an app bundle, and ad-hoc signs it. “Start Daylight at login” uses the installed copy in `~/Applications`.

Check the solar math and the color curve without launching the app:

```bash
swift build -c release --product DaylightChecks
.build/release/DaylightChecks
```

## Layout

- `Sources/Daylight` is the menu-bar app and the preferences panel.
- `Sources/DaylightCore` is the schedule, sunrise and sunset math, and the Kelvin-to-white-point conversion.
- Settings live in the `com.shaneroycroft.daylight` user defaults domain.
