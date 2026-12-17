# Publishing data to Notchbar

An app or script can put live data in the notch panel by writing one small JSON file. Notchbar
watches the folder and picks up changes within about a third of a second.

## Where

```
~/Library/Application Support/Notchbar/items/<name>.json
```

Use one file per publisher. The file name is the publisher's identity, so pick something stable
such as `nordic.json`.

## Format

```json
{
  "bundleId": "com.jeremyfields.NordicConditions",
  "text": "SMR 97% · 0.1″ · 31°",
  "detail": "12 km groomed, 3 trails open",
  "ttl": 900
}
```

| Field | Required | Meaning |
|---|---|---|
| `text` | yes | The short readout: the chip's text and the card's headline. |
| `detail` | no | A second, dimmer line under the name. One line; it is truncated if long. |
| `bundleId` | no | The publishing app's bundle identifier. Ties the data to that app's menu bar item. |
| `title` | no | Row name, for publishers with no app behind them. Defaults to the app's name, then the file name. |
| `action` | no | A URL opened when the item is clicked, such as `myapp://open`. See below. |
| `progress` | no | A number from 0 to 1, drawn as a bar on the item's card. Without it, a readout containing a percentage ("82%") gets a bar anyway. |
| `tint` | no | Colour of the bar and of the glyph: a system colour name (`red`, `orange`, `yellow`, `green`, `mint`, `teal`, `cyan`, `blue`, `indigo`, `purple`, `pink`, `gray`) or `#RRGGBB`. |
| `symbol` | no | An SF Symbol name, such as `timer` or `eye.fill`, drawn in place of the app's icon. An unknown name is ignored. |
| `icon` | no | A single-colour image, base64-encoded (PNG or PDF, 16 KB at most), used when `symbol` is absent or unknown. Only its transparency matters: it is drawn as a template. |
| `live` | no | `true` asks for the item to sit beside the notch. It stays there while the strip or panel is out. See "Beside the notch". |
| `endsAt` | no | A time to count down to, in Unix seconds. Notchbar shows the time left in place of `text` and updates it every second. |
| `startedAt` | no | A time to count up from, in Unix seconds, shown as hours and minutes. Ignored when `endsAt` is given. |
| `duration` | no | With `endsAt`, the countdown's full length in seconds, which gives it a progress bar. |
| `alert` | no | Something worth interrupting for: `{"id", "text", "actions"}`. See "Moments". |
| `activity` | no | What the app is doing, piece by piece, for Ohm to act out. See "Activity". |
| `actions` | no | Up to two buttons on the card, each `{"title": "Pause", "url": "myapp://pause"}`. |
| `ttl` | no | Seconds after the file's last modification at which the data is ignored. |

## How it is shown

Hovering the notch shows one row of chips: each item's icon and `text`. Clicking the notch or the
chevron opens a grid with a card per item: `text` large, then the bar, then `detail`. A readout of
up to eight characters gets a narrow card with two lines of `detail`; a longer one, or one with
buttons, gets a wide card with one line. Items with no readout appear as icons only.

### Beside the notch

An item that publishes `"live": true` is shown in the menu bar row against the notch while the panel
is closed: its glyph and readout, as an extension of the notch itself. Set it only while something is
happening, such as a running timer, and clear it when that ends.

- Two items are shown at most, one on each side of the notch: of those asking, the two that
  started asking most recently. The newest gets the better side and the one before it moves to
  the other; when one stops, the next still live takes its place. If the other side has no room
  even for a glyph, the two share a side, the newer nearest the notch, when there is room for both.
- `live` can be an object instead of `true`, to give the spot its own short readout and leave
  `text` for the chip and card: `"live": { "text": "CI 2" }`, `"live": { "startedAt": 1796960000 }`
  for a time Notchbar counts up from, or `endsAt` for one it counts down to. Text and a time can
  be combined. An empty `text` shows the glyph alone. Keep it to a few characters: there is
  seldom room for more.
- Placement follows the room in the menu bar, which Notchbar measures again every ten seconds
  and whenever the front app or a published file changes. The right belongs to menu bar items and
  the left to the front app's menus, so the room changes as apps and items do.
- An item goes on a side with room for its glyph and readout, the right first. (The Now Playing
  widget's cover is the exception: it goes left first, with its sound bars beside it.) If neither side has
  that, it is shown as its glyph alone, the right first again. If that doesn't fit either, it
  isn't shown.
- An item keeps its spot for as long as it fits. It needs a few points to spare before it moves
  or changes between readout and glyph, so one at the edge of fitting doesn't hop about.
- An item whose own menu bar item is visible isn't shown; it's already on screen.

### Moments

An `alert` makes Notchbar open by itself for about five seconds. It shows the item's glyph, the
alert's `text`, a quieter line with the app's name and the alert's `detail` (or the item's readout,
if there is no detail), and up to two buttons. It then closes, unless the cursor is on it.
Clicking the line opens the item's `action`.

```json
"alert": {
  "id": "run-8841",
  "text": "3 checks failing on main",
  "detail": "2 to review",
  "actions": [{ "title": "Open", "url": "myapp://run/8841" }]
}
```

- `id` names the occurrence. Each id is shown once, however often the file is rewritten, and an
  alert already in the file when Notchbar starts is not shown. Leave the alert in the file; change
  the `id` for the next one.
- `actions` are a `title` and a `url`. A button with no `url` just closes the moment. The last
  button is drawn as the one to press.
- Use it sparingly: a timer finishing, a build failing, a limit crossed. Not routine updates.
- Notchbar may not show it: one app gets at most one moment every 30 seconds, none are shown over
  a full-screen app or while the user is working on a display without the notch, and the user can
  silence an app by right-clicking its moment. An alert that
  arrives while the panel is in use is shown when it closes, if that is within 20 seconds.

#### Standing in for an app's own alert

`"sticky": true` keeps the moment up until a button is pressed, and exempts it from the rate limit
and the full-screen rule. It is for an alert the app would otherwise show itself and is leaving to
Notchbar, such as a timer running out.

Before leaving it to Notchbar, check that Notchbar can show it: it must be running, and the file
`~/Library/Application Support/Notchbar/presenting` must exist. Notchbar keeps that file there
only while a moment would be seen: it has a notch to draw on, and the window being worked in is
on that display. With the laptop closed and docked, or the work on an external display, the app
should fall back to its own alert. The file can be a few seconds behind, so a sticky alert that
does arrive is still shown. Muting still applies, so keep any sound in the app.

### Activity

Ohm, the desktop pet, acts out what apps are doing. `activity` lists it, one entry per piece of work.
It changes nothing in the notch, so use it alongside `live` and `alert`, not instead of them.

```json
"activity": [
  { "id": "run-8841", "state": "working", "kind": "build", "title": "CI · my-repo", "url": "https://example.com/run/8841" },
  { "id": "session-12", "state": "waiting", "title": "my-project" }
]
```

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Names this piece of work. Keep it the same from `working` to how it ended. |
| `state` | yes | See below. An entry with a state Notchbar doesn't know is skipped. |
| `kind` | no | Picks the prop. An unknown one is treated as if it were missing. |
| `title` | no | Names it in Ohm's menu. |
| `helpers` | no | With `working`, how many others are pitching in. Up to four are drawn. |
| `url` | no | Opened by a click on Ohm while it acts out a `waiting`, `succeeded`, `failed` or `news` entry, and from its menu. |

| `state` | What Ohm does | `kind`s |
|---|---|---|
| `working` | Works, with one grille bar lit per entry, for as long as it's listed. | `write`, `read`, `run` (the default), `build`, `deploy`, `timer` |
| `waiting` | Waves with a question mark until it's answered. | |
| `succeeded` | Celebrates, longer if it was seen working for five minutes. Work seen to take under 20 seconds passes without a fuss. A `goal` is always a big one. | `goal` |
| `failed` | Smokes for a few seconds. | |
| `blocked` | Shows a flat battery while nothing is working: a limit is used up. | |
| `ambient` | Goes on in the background: it gives way to everything else and lights no grille bar. With `track`, a stopwatch runs beside Ohm. With `coffee`, it holds a mug. Either keeps it from falling asleep. | `track`, `coffee` |
| `news` | Holds up what arrived for a few seconds. | `plain` (the default), `message`, `alarm`, `power`, `snow` |

- `succeeded`, `failed` and `news` are acted out once per id, so leave the entry in the file for a
  while and drop it when it's old. The same id can end again after it has been `working` in between.
- An entry that disappears while `working` was abandoned. Ohm doesn't celebrate it.
- Give an entry the same `id` as the `alert` about it, if there is one, so Ohm doesn't act both out.
- Entries already there when Ohm comes out are old news.
- Use `ambient` for what lasts for hours, such as tracked time, and `working` for a job that ends. Notchbar
  0.2.0 skips `ambient` entries.
- At most 50 entries are read.
- One thing is acted out at a time: a failure, then something waiting, a success, news, and work.

An app that publishes no `activity` still gets a reaction: an `alert` counts as news, a live countdown
as a `timer`, and anything else `live` keeps Ohm awake.

### Times

A file can't be rewritten every second, so for a countdown or a running clock publish the time
itself (`endsAt` or `startedAt`) and let Notchbar do the counting. Keep `text` as well, for a
reader that doesn't know these fields. Rewrite the file only when the timer changes.

### Glyphs

Publish a glyph all the time, not only while there is something to report. An app with nothing to
show can publish an empty `text` with its `symbol` or `icon`: Notchbar then draws that glyph for
the item, where removing the file would make it fall back to the app's icon and change the
item's look each time its state changes.

By default an item shows its app's icon, which is hard to tell apart at 16 points. Publish `symbol`
or `icon` to show a single-colour mark instead, ideally the one your menu bar item already uses, so
the item reads as the same thing moved. The mark is drawn in `tint`, or white without one, and can
change with your data: an open or closed eye, a filled or empty timer.

- **`bundleId` matches a hidden menu bar item:** the published `text` replaces the readout Notchbar
  would otherwise read through Accessibility, and `detail` is added. Clicking the row still opens
  the item.
- **`bundleId` matches an item that is visible in the bar:** nothing is shown; the bar already has it.
- **No `bundleId`, or no menu bar item for it:** the data gets its own chip and card, clickable
  only if it has an `action`. This is how a script can stand in for a menu bar app.
- **`bundleId` of an app that isn't running:** nothing is shown. The file was left behind, so an
  event-driven app that sets no `ttl` is still safe after a crash.

## Click actions

Without `action`, clicking a row makes Notchbar click the app's menu bar item for you. That depends
on macOS drawing the item somewhere, and on the laptop's own display the lowest-priority items are
never drawn, so they can't be opened that way.

With `action`, clicking the row opens that URL instead. Register a URL scheme in your app and show
your window or panel when it arrives. This works in every display arrangement, moves no cursor, and
makes a row clickable even when there is no menu bar item behind it. `file:` URLs are ignored.

## Rules for publishers

- **Never create the folder.** Notchbar creates it on launch. If it doesn't exist, Notchbar isn't
  installed, so do nothing: no folder, no file. This keeps a publishing app from leaving anything
  behind on a machine without Notchbar. Check each time you publish, so that if Notchbar is
  installed later you start publishing without a restart.
- **Check Notchbar is still installed.** The folder outlives Notchbar, so an app that goes by the
  folder alone keeps writing after Notchbar has been removed. An app should also look Notchbar up
  by its bundle identifier, `com.jeremyfields.Notchbar`, and do nothing when it is missing or in
  the Trash. A script can skip this.
- Write atomically (write a temp file, then rename), so Notchbar never reads half a file.
- Set `ttl` to a few times your update interval. If your app quits or hangs, the row falls back to
  the Accessibility readout instead of showing old data as current.
- Keep the file under 64 KB. Larger files are ignored.
- Delete the file when your app quits, if you can.

## Examples

Swift, from an app:

```swift
struct NotchbarItem: Encodable {
    var bundleId = Bundle.main.bundleIdentifier
    var text: String
    var detail: String?
    var ttl: Double?
}

/// Does nothing unless Notchbar has created its folder and is still installed. The folder outlives
/// Notchbar, so on its own it would keep this app writing after Notchbar has been removed.
func publishToNotchbar(_ item: NotchbarItem, name: String) throws {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchbar/items", isDirectory: true)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDirectory), isDirectory.boolValue,
          let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.jeremyfields.Notchbar"),
          !app.path.contains("/.Trash/") else { return }
    try JSONEncoder().encode(item).write(to: dir.appendingPathComponent("\(name).json"), options: .atomic)
}
```

A sandboxed app can't write to that folder without an entitlement; this assumes the publisher is
not sandboxed. A sandboxed publisher would need a different transport, such as a distributed
notification, which Notchbar does not support yet.

Shell, from a script:

```bash
dir="$HOME/Library/Application Support/Notchbar/items"
[ -d "$dir" ] || exit 0   # Notchbar isn't installed; leave nothing behind
printf '{"title":"Uptime","text":"%s","ttl":120}' "$(uptime | awk '{print $3}')" > "$dir/uptime.json.tmp"
mv "$dir/uptime.json.tmp" "$dir/uptime.json"
```

## Not in the format yet

A priority hint, so an item can ask to be promoted when it matters. It is left out until Notchbar
has behaviour to attach to it.
