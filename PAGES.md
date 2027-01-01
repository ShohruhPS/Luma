# Luma website

The production site is [lumamac.pages.dev](https://lumamac.pages.dev). The original Pages address forwards browser visitors and keeps their section links.

The `website` directory contains the static frontend. Only the private feedback form requires a Pages Function and D1. The app is distributed through GitHub Releases. The browser demo uses local assets and simulated controls. It does not read audio, Bluetooth devices, or files.

## Publish with Cloudflare Pages

Choose one of these workflows when creating a Pages project.

### GitHub integration

Connect [ShohruhPS/Luma](https://github.com/ShohruhPS/Luma) through [Pages Git integration](https://developers.cloudflare.com/pages/get-started/git-integration/). Use the following settings.

| Setting | Value |
| --- | --- |
| Production branch | `main` |
| Framework preset | None |
| Root directory | Leave blank |
| Build command | `exit 0` |
| Build output directory | `website` |

Set build watch paths to `website/*` and `functions/*`. Create a D1 database, run [feedback.sql](feedback.sql) in its Console and add a D1 binding named `FEEDBACK` under the Pages project’s production settings before deploying. Keep all other routes static with [the route configuration](website/_routes.json).

To read submissions, open Cloudflare → D1 → your database → Explore Data → feedback. The form collects only the message. SQLite supplies the row number and UTC timestamp. The function exposes no read endpoint. Limit database access to trusted administrators. Duplicates among the ten latest notes and more than ten submissions in one minute are rejected. This burst limit applies to the whole inbox.

### Direct upload

This option produces a static preview without feedback delivery. Drag the `website` folder or a ZIP of its contents into [Pages Direct Upload](https://developers.cloudflare.com/pages/get-started/direct-upload/). The ZIP should have `index.html` at its root. From the repository root, create it with the following command.

```sh
git archive --format=zip --output=../Luma-Pages.zip HEAD:website
```

Use the dashboard for ZIP uploads. A Direct Upload project would need to be recreated to switch to Git integration later.

## Updating a release

Publish and verify the new DMG first. Update the version in the release link, both download links, and the installation FAQ in `website/index.html`. Check the signing status, release notes, system requirements and README links before publishing.

## Preview assets

The music example references [Currents by Tame Impala](https://open.spotify.com/album/79dL7FLiJFOO0EoehUHQBv). The preview uses album artwork from Now Playing and the Spotify app icon. No music is included. Spotify, Apple, AirPods and GitHub marks and the album artwork belong to their respective owners. Those third-party assets are excluded from the code license. Luma is independent of Spotify and Apple.

The desktop background is an original AI-generated illustration for this preview. The Luma icon and earbud renderings come from the native app.

## Demo geometry

The full display uses a 1470 × 956 MacBook layout with a 179 × 32 camera cutout. The zoom control scales the desktop, menu, and notch together. The interactive panels use browser controls with sample data. To refresh the outlines and media positions after changing the Swift views, run these commands on macOS from the repository root.

```sh
mkdir -p .build
swiftc Sources/NotchShape.swift Sources/NotchGeometry.swift Sources/MediaLayout.swift Scripts/DemoGeometry.swift -o .build/demo-geometry
.build/demo-geometry > website/notch.css
cmp Assets/Earbuds.png website/earbuds.png
```
