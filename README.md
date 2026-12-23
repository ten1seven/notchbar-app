# Notchbar

**[Download](https://github.com/ten1seven/notchbar-app/releases/latest/download/Notchbar.zip)** · [Website](https://ten1seven.github.io/notchbar-app/) · [Publishing guide](PUBLISHING.md) · macOS 15 or later, on a MacBook with a notch. Signed and notarized, and it updates itself.

When menu bar items don't fit beside a MacBook's notch, macOS stops drawing them. Notchbar turns the notch into a place to find them again, with live readouts, buttons and alerts from apps that publish to it.

![Notchbar: the notch opened into a row of live readouts](docs/img/og.png)

## How it works

Notchbar draws one black shape that grows out of the notch, in four sizes.

- **At rest**: up to two things that are happening right now sit against the notch, one on each side: a running timer, a build, a session at work. The newest gets the better side. Each shows its glyph and a short readout where that fits, the glyph alone where only that does, and nothing otherwise.
- **Glance**: hover the notch for one row of the items macOS has tucked away, in your menu bar's order, each with its current readout.
- **Open**: click the notch for a card per app, with a bar, a detail line and buttons. The cog at the bottom left opens Settings.
- **Moments**: when an app publishes an alert, the notch opens by itself with one line and a button or two, then closes. Each alert shows once, an app gets at most one every 30 seconds, none appear over a full-screen app, and a right-click silences an app.

Clicking an item runs the action its app published. For an app that publishes nothing, Notchbar asks macOS to show the hidden items and clicks the real one; if macOS never draws that item, there is nothing to click.

## Built-in widgets

Widgets are made inside Notchbar and behave like published items. Each is off until switched on in Settings, which is also when it asks macOS for the access it needs.

- **Calendar**: your next event today ("Design review in 25m"), with the time, place and how many more follow. In its last 15 minutes it counts down beside the notch and its card gains a Join button when the event has a video-call link (Zoom, Google Meet, Teams, Webex and a few others, found in the event's URL, location or notes). Two minutes before the start it raises a moment with Join. All-day, cancelled and declined events are left out. It is drawn the way Calendar draws things: today's date as a tile for its icon, and a card with the date beside the next three events, each with a bar in its calendar's colour. Clicking the card opens Calendar. It needs full calendar access, which is what macOS requires for reading events; Notchbar never changes them.
- **Reminders**: how many reminders are due today or overdue, and on its card the first three, each with a ring that ticks it off. When a timed one comes due, a moment offers Later or Done. It asks macOS for full access to Reminders, which it needs to read them and to complete one; it never changes anything else.
- **Messages**: how many messages are unread, beside the notch, with a nudge every ten minutes while they stay unread. Only a number is read, never the messages. By default it reads the badge on Messages' Dock icon through Accessibility, and keeps Messages open in the background, hidden, so the badge is there. Opt into "Count without Messages open" to count unread messages in Messages' own database instead, which needs Full Disk Access.
- **Battery**: the charge with a bar, and how long is left or how long until full. A moment when power is connected, and when the charge falls to 20% and to 10% on battery. Needs no permission.
- **Now Playing**: the track in Music or Spotify, with its cover, artist and album, how far through it is, and previous, play/pause and next on its card. While it plays, the cover sits beside the notch. What is playing comes from the broadcast each player posts when a track or its play state changes, which needs no permission. The cover and position come from asking the player itself with Automation, which macOS prompts for once per player; refused, the widget shows the track without them. Music's cover never leaves the Mac; Spotify gives a link, which Notchbar downloads from Spotify's image server. The controls press the keyboard's media keys, using the Accessibility access Notchbar already has. macOS keeps its system-wide "now playing" information from apps like this one, so other players and browser tabs aren't covered. The card, its progress bar and the sound bars take the cover's own colour.

## Ohm

Ohm is a pixel-art pocket radio that floats above your windows and acts out what your apps are up to. It's off until switched on in Settings, and works on any display, with or without a notch.

Ohm has friends who can stand in for it: Volt, a rabbit-eared television; Static, an orange tabby cat; and Lumen, a glowing jellyfish. Pick one under Settings → Desktop Pet, or from the pet's right-click menu. They act out everything Ohm does, each in its own way: Static works at a little slate and curls up to sleep, and Lumen lights a tentacle for each thing under way.

- **At work**: its antenna blinks, its grille lights a bar for each thing under way (up to four), and its screen and props show what kind: typing, a scanning beam, a prompt with level bars, a wall of bricks for a build, a rocket for a deploy, an hourglass for a timer. Tiny radios join in for a Claude Code session's subagents.
- **When something happens**: it waves with a "?" when something needs you, celebrates when work finishes, smokes when it fails, and holds up a message, an alarm clock or a bolt when one arrives. Fresh snow gets a beanie.
- **In between**: it dances in headphones while the Now Playing widget has music on, shows a flat battery when a limit is used up, goes for short walks, and sleeps after ten quiet minutes. While Yield tracks your time a stopwatch runs beside it, and while Awake keeps your Mac up it has a coffee. Either keeps it up too.

It needs no care. Hover over it for a bubble that says what it's acting out and for which app. Drag it anywhere, and click it to open whatever it's reacting to. Right-click to choose which apps it reacts to, preview everything it does, or hide it for an hour. Its walks stay on the display you put it on; a zone (Settings, or right-click, then drag a box) keeps it to one part of one. It stays still with Reduce Motion on.

Ohm listens to the same files as the notch. Claude Usage, GitHub Status, Vercel Status, Nordic Conditions, Yield and Awake publish an `activity` list that says what they're doing; for other apps Ohm goes by their alerts and countdowns. It started out in Claude Usage, and keeps the spot and zone it had there.

## Publishing to it

An app or script writes a small JSON file into `~/Library/Application Support/Notchbar/items/` and rewrites it when something changes. There is no SDK. [PUBLISHING.md](PUBLISHING.md) has the format and the rules, including the one that keeps a publisher from leaving anything behind on a Mac without Notchbar.

These apps publish today: [Menubar Timer](https://github.com/ten1seven/menubar-countdown-timer), [Awake](https://github.com/ten1seven/awake-app), [Nordic Conditions](https://github.com/ten1seven/nordic-conditions-app), [GitHub Status](https://github.com/ten1seven/github-status-app), [Vercel Status](https://github.com/ten1seven/vercel-status-app), [Claude Usage](https://github.com/ten1seven/claude-usage-app), [Meili Status](https://github.com/ten1seven/meili-status) and [Yield](https://github.com/vigetlabs/yield-app).

## Install

Download `Notchbar.zip` from the [latest release](https://github.com/ten1seven/notchbar-app/releases/latest), unzip it, drag Notchbar to Applications and open it. Then allow it under System Settings → Privacy & Security → Accessibility: that is how it reads which items are hidden and opens them. It asks for nothing else, and its only network connection is a daily check for a new version.

## Build and install from source

Requires Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The Xcode project is generated from `project.yml` and isn't checked in. Set `DEVELOPMENT_TEAM` in `project.yml` to your own team first.

```bash
scripts/install.sh
```

This generates the project, builds a Release copy, replaces `/Applications/Notchbar.app` and launches it. With a Developer ID certificate for the team in the keychain, the installed copy is re-signed with it, as releases are, so a source build and a downloaded one share the same Accessibility grant. Without one, it keeps the Apple Development signature.

Notchbar has no Dock icon or menu bar item. To reach Settings (launch at login, the Accessibility status, Quit), use the cog in the open panel, or open Notchbar again while it's running.

macOS ties the Accessibility grant to the signing identity, and a differently signed copy has to be allowed again. That is why the install script matches the release's signature when it can. An installed source build also updates itself like any other copy, so a newer release will replace it.

## Developing

```bash
xcodegen generate
xcodebuild -project Notchbar.xcodeproj -scheme Notchbar -configuration Debug -derivedDataPath build build
```

Run the app with `--snapshot <folder>` to render each state to PNG files and write `layout.txt`, what it measured in the menu bar, without touching the screen. `--items <folder>` draws published files from another folder, and `--calendar-sample <minutes>` adds the Calendar widget with a made-up event that far off:

```bash
open -n -W build/Build/Products/Debug/Notchbar.app --args --snapshot /tmp/notchbar-snap
```

`--ohm-snapshot <folder>` draws everything each character does, and the website's sprite sheets (`ohm.png`, `volt.png` and so on, which go in `docs/img/`). `--ohm` runs Ohm without the notch, next to an installed copy; `--items <folder>` works with it too.

Placement decisions for the items beside the notch are logged:

```bash
/usr/bin/log show --last 5m --info --predicate 'process == "Notchbar" AND category == "resting"' --style compact
```

## Releasing

```bash
scripts/release.sh 0.2.3
```

This bumps the version and build number (and commits that), builds for Apple silicon, signs with Developer ID and the hardened runtime, notarizes with the `notarytool-profile` keychain profile, staples, checks Gatekeeper, and Sparkle-signs `build/release/Notchbar.zip`. It prints the `edSignature` and `length` for the appcast and the remaining steps: add an `<item>` to `docs/appcast.xml`, commit, tag, `gh release create vX.Y.Z build/release/Notchbar.zip`, then push `main`. Every release uses the same zip name, so the website's `releases/latest/download/Notchbar.zip` link always gets the newest one. `--dry-run` builds, signs and zips the current version without notarizing or touching git.

## Updates

Notchbar updates itself with [Sparkle](https://sparkle-project.org). It checks daily against `docs/appcast.xml`, served by GitHub Pages, and installs only zips signed with the EdDSA key whose public half is `SUPublicEDKey` in `project.yml`. The private key lives in the login keychain under the account `notchbar`; back it up with Sparkle's `generate_keys --account notchbar -x key.txt`, because without it no later update can be signed. When a scheduled check finds an update, the open panel's footer and Settings offer it, since a window could open unseen. Copies run from the project's `build/` folder never update themselves.

## Website

`docs/` is the GitHub Pages site, served from `main`/`docs`: one `index.html` with a working demo of the notch, `appcast.xml`, and `img/`. The version shown on the page is read from the appcast. `.claude/launch.json` serves it locally on port 4173.

## Project layout

```
Notchbar/
  App.swift                   App delegate: starts the panel, reopening shows Settings
  AX.swift                    Accessibility helpers
  MenuBarLayout.swift         Reads the menu bar through Accessibility: what is hidden, and the free room
  ItemOpener.swift            Opens a hidden item: its published action, or a click on the real one
  PublishedStore.swift        Watches the items folder and decodes published files
  NotchPanelController.swift  The window over the notch, hover and click handling, moments
  DrawerView.swift            The notch shape and its four sizes
  Settings.swift              Settings window and launch at login
  Updater.swift               Sparkle: the daily check, and offering an update it found
  CalendarWidget.swift        The built-in Calendar widget
  NowPlayingWidget.swift      The built-in Now Playing widget, and its media keys
  Ohm/                        The desktop pet
    PetFeed.swift             Reads published items as things for Ohm to act out, and its settings
    PetBrain.swift            Turns those into one mood at a time
    PetController.swift       Its window, walks, clicks and menu
    PetZone.swift             Keeping it to part of a display
    PetBubble.swift           The bubble that says what it's doing, on hover
    PetCharacter.swift        Who's out: Ohm or one of its friends
    OhmView.swift             The pixel art, drawn in code
    OhmCreatures.swift        The same for Static and Lumen, who aren't gadgets
    OhmDebug.swift            --ohm and --ohm-snapshot
Notchbar.entitlements         Calendar access and Automation under the hardened runtime
  Snapshot.swift              --snapshot rendering
scripts/
  install.sh                  Build and install into /Applications
  release.sh                  Developer ID build, notarized and zipped
  make-icon.swift             Draws the app icon
Spike/                        The first experiments, and a script that restores the display's notch mode
design/                       Renders of each state
docs/                         The website
```

## License

[MIT](LICENSE).
