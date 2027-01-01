# Luma

Control music, set a timer, switch earbuds or share files from your MacBook’s notch. Luma is a native SwiftUI and AppKit menu bar app for Apple silicon MacBooks with a camera cutout, running macOS 15 or later.

**[Download Luma 1.0.2 for Mac](https://github.com/ShohruhPS/Luma/releases/download/v1.0.2/Luma-1.0.2.dmg)** · [Release notes](https://github.com/ShohruhPS/Luma/releases/tag/v1.0.2) · [Build from source](#build-from-source) · [License](LICENSE)

![Luma showing the music player with album art, a scrubber and playback controls](Preview.png)

## Make it yours

- **Minimize delay** in **Settings → Motion and appearance** lets you choose how long the player waits after your pointer leaves. The slider runs from immediate to two seconds in 20 ms steps. The default is 180 ms. An outside click dismisses the player immediately.
- **Restore Defaults** at the bottom of Settings resets the switches, alignment, delay and timer preset. It turns off launch at login and restores automatic updates in the public build. Your current timer, shelf contents, macOS permissions and welcome tour history stay intact.
- The scrubber moves through Core Animation. The album glow curves around the camera and fades with the controls. Luma retains its spring timing and fixed window.
- A hidden player keeps the latest track without redrawing for every metadata packet. Duplicate album covers reuse one thumbnail. When idle, Luma releases its raw trackpad listener. Background media and Bluetooth work uses utility priority so [macOS can schedule it efficiently](https://developer.apple.com/news/?id=vk3m204o).
- The notch uses a pure black base (#000000). The optional artwork glow, the edge highlight and the shadow blend over it.

## Getting around

- The first launch walks through hover, click, drag and Settings. Choose **Replay the welcome tour** to see it again.
- The expanded player picks up the album cover’s color. A single cached tint drives the glow.
- By default, Luma hides the notch during full-screen playback, games and presentations. It checks the foreground window’s bounds on desktop and presentation changes. Some borderless windows can look like full screen, and custom presentation modes may be missed.
- Locking clears the live panel. A short padlock animation marks the session change where macOS permits it. The system lock screen may cover that animation. Under **Motion and appearance**, desktop swipes and Command-Tab share one toggle. Browser tab tucks have a separate toggle.
- Public releases use [Sparkle](https://sparkle-project.org/) to check GitHub daily and install updates automatically when possible. Change either option or check manually under **Updates**. The feed and update archive require signatures from Luma’s update key. This is separate from Apple Developer ID and notarization.

## Start

If you received the disk image, drag **Luma** to **Applications** and eject the image. Open Luma from Applications. A small capsule in the menu bar opens Settings. Luma needs an Apple silicon MacBook with a camera notch and macOS 15 or later.

You can [inspect the 1.0.2 source](https://github.com/ShohruhPS/Luma/tree/v1.0.2), review [third-party dependencies](NOTICE.md), or [build locally](#build-from-source) before deciding whether to run the download. The downloadable build is ad hoc signed and has not been notarized by Apple. If macOS blocks the first launch, check the source of the file before continuing. See [Apple’s guide to opening apps safely](https://support.apple.com/en-us/102445). The distributed app includes its source archive. In Finder, choose **Show Package Contents** on Luma, then open **Contents → Resources → Luma-Source.zip**.

Open **Luma.app**. Move the pointer onto the notch to feel a light tap and see a small peek. Click once to open the player. You can hold the pointer still or move straight to the controls while it opens. Click outside to dismiss it, or move away for the delay you selected. Returning during that interval keeps the player open.

- Start playback to see the cover and four animated bars. You can also click the idle notch to reach the transport controls. If no track is available, Luma shows “Not Playing”.
- With desktop tucking enabled, swipe between desktops or full-screen apps with three or four fingers. Luma starts a 130 ms tuck at the first clear sideways movement. It waits for both finger lift and the desktop change. During a normal swipe, the notch stays tucked for at least 490 ms after lift and 240 ms after the last destination event. Those intervals overlap. Luma checks full-screen visibility and waits for the desktop animation to finish before showing the player. The cover and bars return in one 210 ms motion. Reversing or chaining swipes cancels the pending return. A cancelled swipe or missing notification has a 1.3 second fallback.
- Selecting an app with Command-Tab uses a gentler 210 ms tuck and a 210 ms return. The destination app can activate before its desktop arrives. Luma takes the collapsed panel off screen during the slide and restores it on the destination before revealing the player. Clicking another window or opening Mission Control keeps the compact player steady. If full-screen hiding is enabled, the notch finishes tucking and stays hidden until you leave full screen.
- A detected browser tab switch tucks the wings until you hover, switch apps or the next track starts. Playback continues throughout.
- **Haptic Feedback** is on by default. Turn it off in Settings to silence hover, skip and limit taps. Expanding the player always uses the trackpad’s native click feedback. Tap-to-click adds no vibration. The physical response depends on a compatible trackpad and macOS haptic settings.
- Swipe horizontally with two fingers to skip when the shelf is empty. Drag or click the progress bar to seek when the player exposes a duration.
- Click the capsule menu bar icon for Settings. Right-click for Quit. If the icon is hidden, open the application again in Finder to show Settings.
- Launch at Login starts off. For a permanent login item, move the app to its final location before enabling that option. macOS may ask for approval in Login Items.
- The alignment controls adjust total width and height by up to two points in either direction. Zero uses the hardware measurements.

## Earphones, Focus and meetings

Click the **headphones** icon at the lower right of Now Playing, or click the connection alert itself. The **Earbuds** tab shows paired headsets. Use its arrows or swipe horizontally to select a pair. **Connect** and **Disconnect** act on that device only. The gear opens Bluetooth Settings for pairing, permissions or a manual connection. Use the music note to return to playback.

Turn **Bluetooth earphones** off to hide the tab and stop connection alerts. When enabled, the tab reads an on-demand list, reuses recent results for six seconds and listens for output changes. Luma makes a Bluetooth connection request only when you press an action button. If the Mac asks for Bluetooth permission, allow it to use those controls. Success depends on the device being paired, awake and available.

- **Bluetooth earphones** shows a short card when a Bluetooth audio output connects or disconnects. Recognized AirPods families get distinct artwork. Other earbuds get a generic vector. The choice uses reported vendor and product identifiers, never the display name alone. This cannot authenticate hardware. Luma checks the macOS Bluetooth cache when audio devices change or you use the Earbuds tab. It can show one battery percentage for a headset or separate readings for the left earbud, right earbud and case. If macOS omits a reading, a short-lived local helper checks for it using the paired device’s Bluetooth address. Single readings appear beside **Connected**. Luma leaves unavailable percentages blank. There’s no background battery polling.
- **Focus changes** shows a purple moon when macOS reports a Focus change from the Do Not Disturb key or Control Center. While enabled and awake, Luma listens for system notifications and runs a filtered `/usr/bin/log stream` subscription for this user’s live Control Center Focus banner events. It uses the on/off flag, stores no history and never changes Focus. Turn it off under **Alerts and indicators** to stop both listeners. A change during a desktop switch, an open player or a system indicator can wait up to four seconds. Delivery depends on the macOS version and the state format available. Older notifications with no state can show “Focus changed”.
- **Calendar & upcoming meetings** is off by default. Enabling it requests calendar access for local event reminders. Luma reads upcoming timed events, skips free, declined, canceled and all-day entries, and briefly shows a title and start time five minutes before a busy event. Turning this off stops observation. Titles may be visible while sharing your screen.

## Timer

Click the timer icon at the bottom left of the expanded music card. Choose a preset or hold the minus or plus button to adjust the duration. You can also click Luma’s menu bar icon and type a whole number from 1 to 10,080 minutes into Settings. Choose **Start Timer**. A countdown takes over the compact wings while music continues.

Click the countdown for pause, resume or cancel. Use the music note on the timer page to return to playback controls. Expiry uses a visual and haptic alert. There is no alarm sound. The timer runs independently of system Focus and ends if you quit Luma.

## Media compatibility

When Spotify pauses, the player retains the paused title, position and controls while Spotify's audio stream winds down. A separate active player such as Telegram can still take over.

Luma prefers real Now Playing metadata. When a supported app provides no track information, Luma waits for continuous audio output before showing the app icon. Telegram gets a four-second delay to filter short file-send and notification sounds. Other supported apps use 1.25 seconds. A named Now Playing track appears immediately. Click **Open** to control playback in that app. Audio activity can also mean a voice message or a silent stream. No audio is recorded or sampled, and Luma does not read chats. Title, cover art, seeking and remote transport require the player to publish the corresponding session.

## File Shelf and AirDrop

Drag a file toward the camera cutout to open two targets. Drop on **Shelf** to keep a temporary reference or on **AirDrop** to open the macOS recipient picker. Select a recipient in macOS to share. Luma never picks a recipient.

- Drag a file from the shelf into another app to offer a copy. Hover and click × to forget one item. **Clear** forgets all references. Neither action deletes the original files.
- **AirDrop All** opens the same system picker with all shelf items. When more than three files are stored, use the small arrows to browse.
- While music plays, swipe left inside the expanded player to see the shelf and right to return. The two dots also switch pages. When playback is paused and files are present, clicking the notch opens the shelf.
- Closing the shelf releases previews. References last until cleared, disabled or quit. Files moved or deleted at the source may stop working. Turn off **File Shelf & AirDrop** to clear references and remove the drag registration.

## Battery

The green bolt indicates external power. An amber plug indicates disconnection, and the warning glyph marks 15% or 10% on battery. The percentage and fill stay current for the 2.5 seconds the alert is visible. Hover or use the volume or brightness keys to take over. **Battery Charging Animations** removes the IOKit power source when disabled. Both new features default to on and respect **Haptic Feedback**.

## Build from source

Run these commands from this folder using a current Apple Silicon macOS SDK and Swift command line tools.

```sh
./build.sh
open ../Luma.app
```

The script builds an optimized arm64 executable, treats warnings as errors, packages the included adapter and licenses, applies an ad hoc signature and verifies it. The default destination is the neighboring Luma.app. Pass another destination as the first argument for a separate build. Quit the destination app before replacing it. The build needs no package downloads or Xcode project generation.

Local builds contain no updater, feed, or update networking. To reproduce the public configuration, extract the [Sparkle 2.11.2 distribution](https://github.com/sparkle-project/Sparkle/releases/tag/2.11.2) after verifying the SHA-256 of Sparkle-2.11.2.tar.xz against `5bf1bedbee125ed4de7fa2499969976ba5bd8e2a5bd0c2e3a6ad8757178ac528`. Set `SPARKLE_DIR` to its absolute path and run `./build.sh ../Public/Luma.app public`. Set `LUMA_SOURCE_ARCHIVE` to the path of a zip of the matching Git tree to embed a copy. Use a fresh output folder. The bundled adapter and external framework have their own upstream source and licenses.

For maintainers, use the installer template in `Scripts/Installer.swift` with the version as its argument and `Scripts/disk.py` with dmgbuild 1.6.5. Run both from the release directory containing the public Luma.app. With the disk image beside the app, run `Scripts/appcast.sh /absolute/path/to/release` with the same Sparkle distribution, then publish the verified appcast.xml and DMG together on the latest GitHub release. The private signing key stays in Keychain under the dedicated account `local.luma.notch.updates`. Keep it available for future releases.

## Design and behavior

The screen’s auxiliary areas supply the camera edges. The top safe-area inset supplies its height. A fixed 480 × 264 pt panel mounts its SwiftUI content on first approach or visible activity and stays ready for hover on each notched display while Media Live Activity or File Shelf is enabled. The same interpolated outline drives the black surface, clipping mask and pointer routing. Volume and brightness HUDs pass clicks through.

Hover adds 12 × 5 pt to the resting outline. A click expands it to 328 × 176 pt on a 32 pt cutout. Even with spring overshoot and a one-sided skip stretch the outline fits within 340 × 185 pt. A 70 pt horizontal margin and 79 pt lower margin accommodate the shadow. Opening reveals the rows at 30, 48 and 66 ms. Dismissal lets them fade for 100 ms before the return spring begins. Clicking during a fade cancels the pending return.

The artwork follows a shallow curve around the camera, growing from 19 to 54 pt. The same four bars follow with a slight vertical stretch and keep their playback rhythm through reversals. Only the text, scrubber and transport leave during the 100 ms fade. When tucked, the panel is transparent and the bar animations are removed.

SwiftUI springs retarget the live geometry at the system display cadence. Four Core Animation bars animate at about ten discrete steps per second without reading audio. The playback clock advances locally while open. Grace periods, recoil and HUD dismissal use cancellable one-shot tasks. Sleep tears down panels, input monitors and hardware observers. Wake remeasures the displays and reconnects enabled services.

The compact notch stores playback positions without redrawing for timing alone. Opening the player uses the latest position. Core Animation advances the scrubber between seeks, playback changes and clock corrections. The time labels update when a displayed second changes. The decoder compares a fingerprint of incoming artwork with the previous one so repeated covers reuse the thumbnail and tint. Core Audio changes arriving together share one check.

The empty notch uses AppKit for hover. Luma stops listening for raw trackpad contacts and keyboard shortcuts when there's nothing to tuck. Hiding the notch for a full-screen app also removes the panel's pointer and drag monitors. Luma remembers the latest track and restores the controls when you return. These optimizations run automatically on battery and external power. They do not change animation frame rates, spring timing or haptics.

## Compatibility

Early swipe detection uses the default trackpad through the private MultitouchSupport framework. The callback reduces three- and four-finger contacts to a horizontal gesture start and end. With three-finger drag enabled, Luma listens for four fingers. While a return is pending, Luma checks the display animation flag from the private SkyLight framework when available. Its absence leaves the timing and workspace checks in place. The flag can extend the wait by up to two seconds. Luma keeps no touch history. It does not synthesize gestures, change system trackpad preferences or take over scrolling. AppKit swipe events and supported keyboard shortcuts can also start a tuck. A Space notification alone never starts a late tuck.

macOS can handle Command-Tab without forwarding the shortcut to apps. When a foreground app activates, Luma compares the timing of recent keyboard and mouse input to infer a keyboard switch. Other keyboard-driven app changes can trigger the same animation. This check reads no typed text and needs no extra permissions.

App and Space changes use NSWorkspace notifications. macOS has no single notification for tab changes across other apps. Luma estimates the tab strip from the foreground window’s bounds only in recognized browsers, Finder and supported editors. Telegram and unknown apps are excluded. An adjacent toolbar click can also tuck the wings. Vertical or custom tabs can be missed. Common keyboard shortcuts are matched by modifier and key code only when macOS already permits global key events. Luma does not request additional permissions, inspect tab contents or save keystrokes.

Now Playing comes from the bundled [MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter) stream, which runs under the system Perl interpreter. When the stream exits, Music and Spotify notifications provide a limited metadata fallback. Artwork, seeking, playback commands and progress accuracy depend on the source player and adapter. The app does not request microphone access or fetch artwork over the network.

Core Audio watches the default output and mute state. The built-in brightness listener dynamically resolves private DisplayServices symbols. These and MediaRemote may change with macOS updates. Missing brightness support leaves volume available. Reaching either limit triggers a bounce. Further bounces while holding the key depend on macOS forwarding repeat events. The native system HUD may also appear because Luma does not intercept keys or modify system services.

See [verification](VERIFICATION.md), [attribution](NOTICE.md) and the included GPL-3.0 and BSD license texts.

## Website

The [Luma website](https://lumamac.pages.dev) includes a silent, interactive notch demo. The feedback form needs the Pages Function and D1 to deliver messages. Open [index.html](website/index.html) locally in a browser, or serve the directory with `python3 -m http.server 8080 --directory website --bind 127.0.0.1`. See [Cloudflare Pages setup](PAGES.md) for publishing and asset notes.
