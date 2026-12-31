# Luma

Luma is distributed under GPL-3.0. See LICENSE for terms.

The panel configuration, screen notification handling and Now Playing bridge
adapt patterns from [boring.notch](https://github.com/TheBoredTeam/boring.notch/tree/b7611bbf32c627a3427408fc142486900d71a23f)
by TheBoredTeam and contributors, including Harsh Vardhan Goswami
(BoringNotchWindow.swift) and Alexander (NowPlayingController.swift).
Luma replaces the window layout, event routing, state transitions, rendering,
media decoding and settings. These changes are dated 2026-12-31.

The included MediaRemoteAdapter framework and Perl script come from that
revision's mediaremote-adapter directory. Copyright © 2025 Jonas van den Berg
and contributors, [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter).
BSD 3-Clause terms are in Vendor/LICENSE (Adapter-LICENSE in the app).

The public release includes [Sparkle 2.11.2](https://github.com/sparkle-project/Sparkle/tree/2.11.2)
under its MIT and included third-party licenses. The application includes the distribution's
license file as Contents/Resources/Sparkle-LICENSE. Default local builds omit Sparkle.
