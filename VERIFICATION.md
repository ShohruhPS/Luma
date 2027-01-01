# Luma 1.0.2 verification

## Click and Focus checks

- On a notched MacBook Air, the panel accepted a stationary click at the top edge and settled at 328 × 176 pt. A queued click still opened the player after the simulated cursor had already reached the controls. The panel passed clicks through outside the visible outline as the spring caught up. The user confirmed the player opened and stayed open on a physical click in the local build.
- Tests covered clicks during peek and retraction, re-entry, dismissal, preference changes and desktop swipes. The panel stayed at 480 × 264 pt. Expansion added no haptic.
- The Focus decoder recognized all ten recorded on/off events from the moon key and Control Center. A separate process emitted synthetic live events under a test identity. Both alerts displayed and dismissed. The tests also cover rapid reversals, duplicate notifications, stale alerts, stopping the listener and interruptions by the open player, volume indicator and Space transitions. The final listener has not been confirmed with a fresh physical Focus switch. Delivery depends on what macOS reports.

## Previous motion measurements

On a 60 Hz M5 MacBook Air, the Command-Tab test recorded 13 width samples during the tuck, from 241 pt down to the 179 pt cutout. Twelve simulated desktop switches replayed different arrival times. The player first grew 308–326 ms after the destination notification. A separate reversal test sent its Space notification just 50 ms after the last finger lift. The first visible growth occurred 501 ms after that notification. In this test, intervals in the middle half of the reveal ranged from 16.39 to 16.89 ms. The longest interval across that reveal was 16.89 ms. The equalizer reused the same four layers. Its animations stopped while tucked.

The fixture exercises held, cancelled and reversed swipes, a pause during a swipe, and an interrupted expansion. A separate test feeds activation and Space notifications in both orders and checks that they cannot restart a completed tuck. The display checks exercise full-screen suppression and return. Additional tests simulate motion continuing after a desktop notification, motion resuming just before the first frame, a superseded display check and a late app activation. These are simulated event sequences, without a new physical trackpad recording. The notch animates inside a stationary 480 × 264 pt panel. These measurements come from live outline callbacks. They cannot establish the frame rate on a 120 Hz display or reproduce all physical gestures and window manager loads.

## Live desktop check

The integration check observed two native full-screen transitions on the test Mac. It injected a swipe start, finger lift and immediate Space notification at the start of actual display motion. The animation signal lasted 507 ms and 504 ms. The player first grew at 618 ms and 606 ms, respectively. In both runs the visible width increased from 184 pt to 243 pt without reversing, and none of the growing frames coincided with the motion flag. This checks the return against real macOS motion. It does not exercise the physical finger sensor.

One run of the cancelled-swipe test and one run of the energy test stopped on timing assertions. Both passed twice on the same binary when repeated. The initial failures remain unexplained.

## Resource checks

For the 1.0.2 public configuration on a 10-core M5, median combined memory was approximately 22 MB. The medians reported by macOS `top` were 13 MiB for Luma, 5,521 KiB for the media helper and 2,512 KiB for the Focus listener. The three processes together averaged 0.12% of one CPU core. Onboarding and update checks were disabled for this test. Media and Focus were enabled. After five seconds to settle, we discarded the initial reading and recorded 15 samples at two-second intervals. These measurements cover the test processes alone, excluding WindowServer, system services and any other running copies. An open player, artwork or file previews can raise memory use. The sample does not measure battery life.

In a 30-second sample of the Luma 1.0 public configuration on a 10-core M5, macOS top reported a median of 18.0 MiB for Luma and 7.2 MiB for its media helper, about 26.4 MB combined. Average CPU on the one-core scale was 0.11% for Luma and 0.00% for the helper. The run skipped onboarding and automatic checks, allowed five seconds to settle, and used 15 two-second samples after excluding the first top reading. These short process measurements exclude WindowServer and the display. Using the player, file previews, settings or updater can increase usage.

The decoder reused the previous thumbnail during a burst of 40 repeated album covers. The player emitted zero redundant change notifications during that burst, during 20 hidden track changes and during 100 metadata updates with the timer page visible. The checks also verify changed or removed artwork, the last track on return, and disconnection of unnecessary gesture listeners at rest.

## Behavior

- The settings tests use a separate preferences suite. They check the default 180 ms delay, a custom timeout, immediate dismissal, re-entry, a missed mouse release, clicking outside and restoring all app preferences. Restoring defaults preserved the active countdown. The tests leave the real login item and updater settings alone.
- The tests cover compact playback, the album glow, seeking, repeated controls, volume and brightness limits, drag targets, the file preview size, the silent audio fallback, and disabled features.
- Temporary pasteboard items exercise the AirDrop target without sending files. During development, the Earbuds test recovered a connected third-party headset’s 80% reading after clearing the in-process levels. The fresh read runs only if a connected device is missing a value. Fixtures cover separate left, right and case levels, missing readings, explicit zero, disconnected devices and duplicate names. Meeting notifications and sleep transitions use fixtures. Physical haptics, real device pairing, calendar authorization, hardware sleep and whole-device battery life require separate testing.

## Run locally

Use the repository root on a MacBook with a notch and the default feature switches. The diagnostic build renders temporary panels and simulated content.

```sh
./build.sh ../LumaTests.app test
app=../LumaTests.app/Contents/MacOS/Luma
LUMA_RELEASE=1 "$app"
LUMA_FOCUS=1 "$app"
LUMA_SWIPE_ONLY=1 "$app"
LUMA_SWITCH=1 "$app"
# Optional. After the readiness message, switch another window to full screen.
LUMA_SPACE_LIVE=1 "$app"
LUMA_EARBUDS=1 "$app"
LUMA_CYCLES=12 "$app" -minimizeDelay 0.18
LUMA_ENERGY=1 "$app"
LUMA_NEW=1 "$app"
LUMA_ACTIVITIES=1 "$app"
LUMA_AUDIO_TEST=1 "$app"
LUMA_OFF=1 "$app" -shelf NO -battery NO
```
