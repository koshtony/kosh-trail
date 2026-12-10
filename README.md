# kosh-trail

Offline-first hiking safety app for Android. It records your ascent, talks you back onto
the trail on the way down, and keeps a hiking group together over a Bluetooth LE mesh.
It needs no mobile signal, internet or servers.

- **Flutter** (`lib/`): rendering, controls, trail canvas, group radar.
- **Kotlin** (`android/app/src/main/kotlin/com/koshtrail/kosh_trail/`): GPS, BLE mesh,
  distance maths and voice alerts, all inside a foreground service.

## Architecture

```
Flutter UI isolate                     Native (Kotlin), one process
──────────────────                     ─────────────────────────────────────────────
KoshController                         KoshTrailService  (FGS location|connectedDevice,
 ├ ValueNotifier<HikeStatus>             partial wake lock, ongoing notification + Stop)
 ├ ValueNotifier<Telemetry>                    │ lifecycle
 ├ ValueNotifier<GroupSnapshot>        KoshEngine  (serial Dispatchers.Default view, lock-free)
 ├ ValueNotifier<BleStatus>              ├ LocationSource  Fused (GNSS, offline) │ LocationManager fallback
 ├ ValueNotifier<KoshConfig>             ├ TrailEngine     ascent recorder, reversed descent polyline,
 └ TrailGeometry (incremental Path)      │                 point-to-segment deviation, 3-reading debounce
        ▲            │                   ├ BreadcrumbStore SQLite (WAL), batched transactions on "kt-db"
        │ EventChannel│ MethodChannel     ├ MeshEngine      BLE advertiser + HW-filtered scanner on "kt-ble"
        │ ≤1/s, 2 s  │ commands/config   ├ PeerTable       ConcurrentHashMap<MemberId, PeerState>
        │ heartbeat  ▼                   ├ ProximityEngine guide↔member + member↔member rules
  kosh_trail/state   kosh_trail/control  ├ VoiceAlerts     TTS + audio focus (duck) + ToneGenerator
                                         ├ Notifier        channels, alert notifications w/ Acknowledge
                                         └ Simulator       mock GPS walker + virtual peers
```

- Sensor data never crosses the bridge raw. Kotlin computes distances and pushes a snapshot
  at most once per second (2 s heartbeat), and immediately on a state change.
- The trail polyline is never pushed. Flutter pulls only new points with
  `getTrail(from)` as a `Float64List` and extends a cached world-space `Path`.
- Each UI concern has its own notifier with value equality, so a GPS fix repaints the
  canvas but does not rebuild the roster.
- The canvas draws the cached path under one canvas transform. The safe corridor is the
  same path stroked at `2 × threshold` metres in world units.

## BLE mesh packet (13 bytes, binary, zero-allocation codec)

A legacy advert is 31 bytes. A non-connectable advert has no Flags AD. A 128-bit Service
Data AD costs 2 + 16 bytes, which leaves **exactly 13 bytes** of payload:

| byte | field |
|---|---|
| 0 | `vv g f a hh e`: version(2) · guide · hasFix · alert(off-trail) · hops(2) · ended (the organiser closed the event) |
| 1–2 | groupId, uint16 BE |
| 3 | memberId, uint8 (1–254) |
| 4–7 | lat, int32 BE, deg × 1e7 (~1.1 cm) |
| 8–11 | lon, int32 BE, deg × 1e7 |
| 12 | relays: age, seconds since the origin sent it (relays add hold time). Own packet (age always 0): bit0 = this phone also sends long range |

- **Service UUID:** `6b6f7368-2d74-7261-696c-6d6573680001`.
- **Screen-off scanning:** the `ScanFilter` matches UUID + version + groupId in the
  controller. That keeps scanning alive with the screen off and drops other groups'
  adverts before they wake the CPU.
- **Advertising:** uses an `AdvertisingSet`. The payload is updated in place every 1.25 s,
  alternating this phone's own packet with a relay of a fresh peer (≤ 2 hops). A straggler
  out of the guide's direct range is still reported through members in between.
- **Relay choice** (`RelayPicker`): people more than 25 m (GPS) from the guide who should
  hear them get every other relay slot; that's their assigned guide, else the nearest guide,
  else the group's centre. They leave that list under 20 m. Everyone else takes turns in the
  slots between, so nobody is skipped: with E edge people and N others, an edge person is
  repeated at least every 2·E relay slots and anyone else every 2·N.
- **Adaptive radio:** the advert always runs at the fast interval (~10 a second) and is
  never restarted. Scanning goes continuous for at least 60 s when an alert is live, someone
  is within 80 % of a limit, or a signal is fading (a peer silent > 10 s or heard below
  −88 dBm), and is balanced otherwise. Scan-mode switches are at least 30 s apart and respect
  Android's 5-scan-starts-per-30 s limit.
- **Long range (hybrid, 1.1.4):** phones with Bluetooth 5 long range (LE Coded PHY) also send
  every packet on it (a second advertising set, 4 a second) and set the flag in byte 12.
  Older versions read it as "1 s old", which is harmless. A phone adds long-range
  *listening* only when someone who sends it has been quiet on the normal radio for 10 s
  (and relays aren't reaching them either), and keeps it while long range is their only
  direct link. It runs only on top of continuous scanning, so normal listening keeps at
  least the everyday (balanced) share. If the phone refuses long range it falls back to
  normal. Check → Radio diagnostics shows "Long range"; the roster adds "· long range".

## Safety rules

| Rule | Default | Behaviour |
|---|---|---|
| Off-trail (descent, or ascent along a followed trail) | 25 m, 10–100 m live | 3 readings beyond → alert; 3 within (threshold − 5 m) → "Back on trail."; reminder every 30 s |
| Guide ↔ member | 50 m | Fires when distance > max or no packet for 45 s (shown as "Weak signal" after 10 s); needs 2 consecutive checks; clears below 90 % |
| Nearby (everyone, guides too) | 1 person within 40 m | Fewer → alert after 2 checks, with the nearest person's distance and direction; clears within 90 % |
| Repeats | 45 s per pair | "Acknowledge" / "Regrouped" snoozes 3 min or until the condition clears |

Points with GPS accuracy worse than 20 m are ignored. Breadcrumbs are at least 5 m apart.

**Guide + nearby (1.1.6).** Both checks always run on every phone; there is no mode to switch.
They replace the old member-to-member rule (every pair under one guide within 40 m), which
fired whenever a sub-group strung out along a trail.
- **Guide check** catches anyone, or a group, getting too far from their guide or going silent.
- **Nearby check:** you're OK while at least N people (1–5, default 1) are within "Near =
  within" (default 40 m). Near is by GPS; if either side has no fix, being heard directly on
  the normal radio in the last 20 s counts. In a group smaller than N + 1, everyone else is
  enough. **You** get "Nobody near you" (or "Only 1 of 2 near you"). **Your neighbours** get
  "Lost contact: Ann" when someone who was near them when last heard goes silent for 45 s;
  someone who drifted away while still heard doesn't alert you. **Walking partners** (near
  you in the last 3 minutes) also get "Left alone: Ann, 55 m south" when Ann is still heard
  but has nobody within the near distance. Only people your phone hears with a GPS fix
  count as "near her", so a rare false alert is possible.
- **No double alerts:** while a guide alert is active on a phone, its nearby alert stays
  quiet, and a guide's "lost" replaces "Lost contact" for the same person.
- **Single file:** "Near = within" must be more than the usual gap between people (about
  twice the gap if you ask for 2 people, so the first and last person also have 2 near).
  Very long lines need guides spread along them, because each member must stay within the
  guide limit of their own guide.

## Events and rosters (offline)

Everything happens on the **Roster** tab.

**Organiser**
1. **Create a roster**: name the event and choose its last day (or no end date). The
   organiser's phone becomes #1, and a fresh five-digit group code is generated.
2. **+ Guide / + Member**: type names only. Numbers are given out automatically, counting up
   (#2, #3, …). A removed person's number is not reused.
3. Assign members to guides, or use **Auto-Balance**.
4. Share the event:
   - **Share roster code** sends one `KT2:…` message for everyone; each person picks their name.
   - **Send personal invite** (⋮ next to a name) sends that person a code that signs them in
     directly.
   Both travel over Quick Share, Bluetooth, SMS or any messenger. Share again after changes.
5. **End event & delete roster**: the roster is deleted, and its code is refused on this
   phone from then on. With **Tell nearby phones**, the phone keeps advertising the event's
   group with the *ended* flag for 10 minutes. It starts monitoring for this if needed.
   Phones that hear it, directly or through relays, delete the roster too.

**Guides and members**
1. **Join an event**: paste the message. A personal invite shows who you are; otherwise pick
   your name.
2. **Register**: the phone takes that number, role and group code.
3. **Leave event** drops it on that phone only.

**Expiry**
- After the last day, every phone deletes the roster by itself. Mid-hike, it waits until
  the hike ends.
- Ended or expired codes are refused when pasted.

**Offline limits**
- There is no server, so "delete" cannot reach a phone that is out of Bluetooth range when
  the event ends.
- The last day is the guarantee; the *ended* broadcast is best effort.
- A phone that never heard it could still join with the old code until that day.

**No organiser?** **Join with a group code**: everyone types the same group code and a
different number. That is enough for the radar and the distance alerts, without names.

## Trails: colours, saving, sharing

**On the map:** the way up is **green**, the way down (as walked) is **yellow**, and any
part walked off trail is **red**. A followed trail is a wide grey line.

**Save:** after **End hike** the app asks for a name; or tap **SAVE** on the "Hike done"
strip. Saving again updates the same trail.

**Saved trails** (bookmark button next to Start ascent):
- **Share (GPX file)** sends the trail through any app (WhatsApp, Bluetooth, email). GPX
  opens in other map apps too.
- **Open a GPX file** adds a trail from a file. Opening a `.gpx` file with kosh-trail does
  the same.
- **Follow this trail**: on the way up, leaving it raises the same off-trail alerts, and
  the top card shows the distance *to the end*. On the way down your own ascent is used.

Trails live in SQLite on the phone (`saved_trails`); nothing is uploaded.

## Map and radar (1.1.0)

- **Map grid:** a line every scale-bar step ("grid 200 m") and fainter lines between.
  **+ / −** zoom, the fit button (or double-tap) shows the whole trail.
- **Full screen map:** the expand button. Adds **follow me** (keeps you centred) and a
  short status line. Turning the phone sideways works there.
- **Full screen radar:** the expand button on the radar card, or tap the radar. Rings go to
  the screen edges; pinch or **+ / −** to change the range, the fit button for auto.
- **Group page:** distance limits are at the top.

**Updating keeps your data.** Install the new APK over the old one (same package, same
signing key, higher version code). Settings, the trail in progress and saved trails stay;
the database moves from v1 to v2 by adding columns and tables only. Don't uninstall first:
that deletes the data.

## Build, test, run

```bash
flutter pub get
flutter analyze
flutter test                                      # Dart: models, roster tools, widget flow
(cd android && ./gradlew :app:testDebugUnitTest)  # Kotlin: geo, packet, peer table, trail, proximity
flutter build apk --release --split-per-abi
```

minSdk 26 (Android 8.0), targetSdk 35. Release builds are still signed with the debug key;
add a real signing config before shipping.

## Logo and icons

The mark is the loading animation's hiker frozen mid-stride: cap, backpack and a trekking
pole planted ahead, on the trail with peaks behind, on a black badge. `lib/ui/logo.dart`
builds it from the loader's own pose (`HikerPose`) and drawing constants, so changing the
loader changes the logo. The in-app logo paints from it, and so does this generator:

```bash
flutter test tool/generate_icons_test.dart
```

The generator writes:
- the adaptive launcher icon (background, foreground, and the monochrome layer for Android 13
  themed icons);
- the status-bar notification icon and the legacy PNGs;
- `branding/`: an SVG, a 1024 px PNG, and the 512 px Google Play icon.

`test/logo_test.dart` fails if the checked-in icon files no longer match the artwork (for
example after a change to the loader): re-run the generator.

## Verification (Step 5)

**Indoors (simulation).**
1. Turn on Check → Developer: simulation.
2. Start Ascent, wait about 60 s, then Start Descent.
3. About 35 s into each 100 s cycle the walker drifts 45 m off the trail. Expect the
   off-trail voice + notification, then "Back on trail."
4. Virtual peers cover the group rules: one walks out to 75 m, one goes silent for 40 s
   (lost-signal alert), and the simulated guide wanders to 70 m.
5. **Force drift off trail** holds the walker off the trail on demand.

**Background survival (real phone).**
1. Battery Check → Unrestricted. Start a hike and lock the phone for 20+ minutes. Then:
   ```bash
   adb shell dumpsys activity services com.koshtrail.kosh_trail | grep -E "isForeground|types="
   adb shell dumpsys power | grep kosh-trail          # PARTIAL_WAKE_LOCK held
   adb logcat -s KoshTrailEngine KoshTrailMesh KoshTrailDB
   adb shell dumpsys deviceidle force-idle            # Doze, on devices that allow it
   ```
2. The breadcrumb count should keep growing, and Radio diagnostics should show rx packets
   rising from a second phone.

**Frame rate.**
1. Run `flutter run --profile` and open the DevTools performance overlay. Pan and zoom the
   trail canvas, and open the radar, while the simulator is running.
2. `adb shell dumpsys gfxinfo com.koshtrail.kosh_trail framestats` reports jank.

## Notes and limitations

- **"Mesh"** here is a broadcast-and-relay mesh over BLE advertisements. It is not the
  Bluetooth SIG Mesh profile, and no connections or pairing are involved.
- **memberId** is a uint8 (≤ 254 per group). That trade-off keeps the packet inside one
  legacy advert.
- **Voice** needs a TTS engine. Without one, the app plays chimes only and the Pre-hike
  check says so.
- **Battery:** a partial wake lock is held only while monitoring runs. That is what lets the
  45 s lost-signal check and voice alerts fire with the CPU otherwise asleep.
- **Play Store:** the app deliberately does not use `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`.
  Publishing still requires the background-location declaration and the Android 14+
  foreground-service type declarations (location, connectedDevice) in Play Console.
