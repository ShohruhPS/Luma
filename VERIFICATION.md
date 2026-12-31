# Luma 1.0 verification

## Motion

On a 60 Hz M5 MacBook Air, the Command-Tab test recorded 13 width samples during the tuck, from 241 pt down to the 179 pt cutout. Twelve simulated desktop switches replayed different arrival times. The player first grew 197–217 ms after the destination notification. During a separate swipe test, intervals in the middle half of the reveal ranged from 16.62 to 17.93 ms. The longest interval across that reveal was 18.51 ms. The equalizer reused the same four layers. Its animations stopped while tucked.

The fixture exercises held, cancelled and reversed swipes, a pause during a swipe, and an interrupted expansion. A separate test feeds activation and Space notifications in both orders and checks that they cannot restart a completed tuck. The display checks exercise full-screen suppression and return. The notch animates inside a stationary 480 × 264 pt panel. These measurements come from live outline callbacks. They cannot establish the frame rate on a 120 Hz display or reproduce all physical gestures and window manager loads.

## Resource checks

In a 30-second sample of the public configuration on a 10-core M5, macOS top reported a median of 18.0 MiB for Luma and 7.2 MiB for its media helper, about 26.4 MB combined. Average CPU on the one-core scale was 0.11% for Luma and 0.00% for the helper. The run skipped onboarding and automatic checks, allowed five seconds to settle, and used 15 two-second samples after excluding the first top reading. These short process measurements exclude WindowServer and the display. Using the player, file previews, settings or updater can increase usage.

The decoder reused the previous thumbnail during a burst of 40 repeated album covers. The player emitted zero redundant change notifications during that burst, during 20 hidden track changes and during 100 metadata updates with the timer page visible. The checks also verify changed or removed artwork, the last track on return, and disconnection of unnecessary gesture listeners at rest.

## Behavior

- The settings tests use a separate preferences suite. They check the default 180 ms delay, a custom timeout, immediate dismissal, re-entry, a missed mouse release, clicking outside and restoring all app preferences. Restoring defaults preserved the active countdown. The tests leave the real login item and updater settings alone.
- The tests cover compact playback, the album glow, seeking, repeated controls, volume and brightness limits, drag targets, the file preview size, the silent audio fallback, and disabled features.
- Temporary pasteboard items exercise the AirDrop target without sending files. The Earbuds test read a single 70% battery level from a connected third-party headset through IOBluetooth. Fixtures cover separate left, right and case levels, missing readings, explicit zero, disconnected devices and duplicate names. Meeting notifications and sleep transitions use fixtures. Physical haptics, real device pairing, calendar authorization, hardware sleep and whole-device battery life require separate testing.

## Run locally

Use the repository root on a MacBook with a notch and the default feature switches. The diagnostic build renders temporary panels and simulated content.

```sh
./build.sh ../LumaTests.app test
app=../LumaTests.app/Contents/MacOS/Luma
LUMA_RELEASE=1 "$app"
LUMA_SWIPE_ONLY=1 "$app"
LUMA_SWITCH=1 "$app"
LUMA_EARBUDS=1 "$app"
LUMA_CYCLES=12 "$app" -minimizeDelay 0.18
LUMA_ENERGY=1 "$app"
LUMA_NEW=1 "$app"
LUMA_ACTIVITIES=1 "$app"
LUMA_AUDIO_TEST=1 "$app"
LUMA_OFF=1 "$app" -shelf NO -battery NO
```
