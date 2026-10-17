# Daylight

Daylight is a macOS menu-bar app that warms the screen as the sun goes down and cools it again before you wake. It is a menu-bar item only. There is no Dock icon, and the preferences panel is released when you close it.

The idea belongs to [f.lux](https://justgetflux.com). I used f.lux for years, and the evening still feels wrong without that shift from daylight to a warmer screen. Daylight is my own small version of that ritual: local sunrise and sunset, a few temperatures, and a process meant to stay light. It is not affiliated with f.lux, and it is not a copy of it.

## What it does

- Holds your daytime color after you wake, then eases toward the sunset color over the hour around sunset.
- Eases from sunset to bedtime over the next 90 minutes, holds that color overnight, and eases back to daytime in the hour before you wake.
- Keeps the daytime color until a clock time you choose when the sun sets earlier than that. A later sunset still follows the sun. The default is 17:00.
- Looks up sunrise and sunset from a city search or from your current location. A searched city is saved on this Mac. If you use current location, Daylight checks it again once after the Mac wakes. It does not keep a location session running.
- Remembers wake time, the earliest evening, colors, place, skipped apps, and whether to start at login.
- Keeps the color shift in fullscreen. Skips it only while an app you added with Skip is in front. The original color comes back when you leave that app.

Color temperature runs from 1900 K to 6500 K in steps of 50 K. 6500 K is an unchanged screen. 1900 K is the warmest the slider allows. Recommended bedtime is 2300 K.

Presets are Recommended (6500 / 3400 / 2300), Halogen, Candlelight, and Ember. Anything else is saved as custom colors.

## Using it

Click the menu-bar icon to set colors, wake time, the earliest evening, location, and apps to skip.

Right-click it to see the current temperature and the next change. From that menu you can pause for an hour, pause until sunrise, pause until wake, or quit. Quitting, pausing, and having no location all restore the display’s original color.

Scroll up on the icon to warm the screen for the rest of the night, and scroll down to cool it. That nudge clears at wake.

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
- Settings live in the `com.shaneroycroft.daylight` user defaults domain, on this Mac only.

Location search uses Apple’s geocoder. Daylight has no account and no analytics.
