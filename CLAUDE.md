# Nearby — context for Claude

iOS app: local events within 100 miles of Reno, on a map, with a local
notification when the user is near a venue that has something on tonight.
Built for a small friend group. Read `README.md` for the full rationale.

## Current state — read this first

- **The Swift compiles** as of 2026-09-07, against Xcode 26.6 / iOS 26.5 SDK:
  clean build, no warnings. It had been authored on Windows and never seen a
  compiler; exactly one real error surfaced, plus one latent Swift 6 problem.
  Both are described under "Decisions" below.
- **It runs on the simulator** (first time 2026-12-25), on a Mac that GitHub
  provides: `.github/workflows/ios.yml`. Every push that touches `ios/` builds
  it, runs the tests, and attaches a picture of each screen (`gh run download
  -n screens-macos-26`). That is how to check UI work from Windows. **It has
  not been on a real iPhone**, so arrival alerts are still untested.
- **Event data and its presentation were both reworked on 2026-12-25.** See
  "How events are presented" below before changing either screen.
- **The pipeline is live in production again** (2026-12-25): 789 events
  published, 44 tests passing. It had been stopped since 2026-11-07, when
  GitHub disabled the workflow after 60 days without a commit.
- **The 5-minute trigger is live** (since 2026-12-25): the `nearby-scheduler`
  Worker in the owner's Cloudflare account. It is working if `gh run list` shows
  a `workflow_dispatch` build every 5 minutes; otherwise builds come from the
  hourly backup. **Its GitHub token expires 2027-12-25**; to replace it, see
  `scheduler/README.md`.
- `TICKETMASTER_API_KEY` is set as a repo secret and works. SeatGeek returned
  nothing in the last production snapshot, so its key is probably missing.
- `health.json`, published beside the snapshot, shows which sources are broken.
- **Not yet on the App Store.** See `docs/APP_STORE.md`.

## Placeholders that must be replaced before anything works

| File | Value | Status |
|---|---|---|
| `ios/Nearby/Support/AppConfig.swift` | `snapshotBaseURL` → your GitHub Pages URL | done |
| `ios/project.yml` | `PRODUCT_BUNDLE_IDENTIFIER` → `com.learnerkang.nearby` | done |
| `ios/project.yml` | `DEVELOPMENT_TEAM` → 10-char Team ID | **still empty.** Only needed to install on a device or submit; the Simulator builds without it |
| `ios/Nearby/Support/AppConfig.swift` + `ios/Nearby/Info.plist` | `backgroundRefreshTaskID` must match `BGTaskSchedulerPermittedIdentifiers` **in both files** or the scheduler silently refuses to run | done, both `com.learnerkang.nearby.refresh` |

## Architecture, and why

**There is no backend.** A GitHub Actions job, started by `scheduler/`, builds a static JSON snapshot
every 5 minutes and publishes it to GitHub Pages. The app downloads it and does
all location matching on-device.

This was a deliberate reversal of the original plan to host on the owner's
MacBook — a laptop that sleeps cannot serve an app. The static-snapshot design
costs $0/month, has nothing to keep running, and means **the user's location
never leaves the phone**. That last point is load-bearing: it is stated in the
App Store review notes and in `PrivacyInfo.xcprivacy` as "Data Not Collected".
**Adding any analytics, crash reporting, or backend call makes those filings
false and must be accompanied by updating them.**

## Commands

```bash
cd pipeline
pip install -r requirements.txt
python -m nearby.cli              # build snapshot into ../site/
python -m pytest tests -q         # 49 tests
python verify_snapshot.py ../site/events.json
```

Works with no API keys — Ticketmaster and SeatGeek skip with a warning and the
other sources still produce a usable snapshot.

```bash
brew install xcodegen && cd ios && xcodegen generate && open Nearby.xcodeproj
```

## Decisions that should not be silently undone

- **`robots.txt` is honoured by default** (`pipeline/nearby/sources/base.py`).
  `pioneercenter.com` and `nevadawolfpack.com` disallow crawling; we do not
  scrape them, because Ticketmaster and SeatGeek carry their inventory legally.
  Do not add scrapers for those sites, and do not add ticketing-site scrapers
  before App Review.
- **`AppEnvironment` is `@MainActor`.** Its original comment said the opposite,
  reasoning that it is built from `App.init`, which is nonisolated. That is no
  longer true — SwiftUI's `App` is main-actor-isolated, so the singleton is
  already constructed on the main actor, and `EventStore` (also `@MainActor`)
  cannot be built anywhere else. `LocationManager` stays nonisolated on
  purpose; region callbacks really do arrive off the main actor.
- **`BackgroundRefresh.handle` uses `Task { @MainActor in }`.** iOS invokes the
  BGTask handler from a nonisolated context, so reaching `AppEnvironment.shared`
  without the hop is a cross-actor access — a warning in Swift 5 mode and a
  hard error under Swift 6. Do not drop the annotation.
- **The 20-region iOS cap shapes `GeofenceCoordinator`.** One region per
  *venue* (not per event), 19 nearest venues, plus a 20th "recompute" bubble
  around the user that triggers re-selection when they move. Regions are
  reconciled by diffing, not cleared and re-added — re-arming a region the user
  is already standing inside re-fires the entry callback.
- **`Event.to_json` uses `v is not False`, not `v != False`.** In Python
  `0.0 == False`, so the naive filter silently dropped `price_min` from free
  events. Do not "simplify" that back.
- **Dedupe needs the token-prefix rule** in `_titles_match`. Fuzzy ratio alone
  scores "Ty Segall" vs "Ty Segall & Freedom Band" at 0.63 and misses it;
  support acts are the common real-world case.
- **`start_is_estimated`** marks times the pipeline inferred (Cargo publishes
  no year and often no time). The UI renders these as "~8:00 PM". Do not
  present inferred times as exact.
- **Sources ruled out, and why.** Do not add these without permission:
  - *Facebook*: automated collection is banned and there is no public event API.
  - *Craigslist, Eventbrite*: their terms prohibit scraping. Eventbrite's API
    works per organiser or venue ID, which is allowed but needs a key.
  - *Meetup*: search pages are blocked by robots.txt, calendar feeds need a
    signed link, and the API needs a paid Meetup Pro account.
  - *CitySpark* (runs This Is Reno's calendar): has the best community data,
    Atlantis included, but its terms forbid redisplay. They sell a feed; ask.
  - *Atlantis, Pioneer Center, Nugget*: their own sites block bots.
  - *visitcarsoncity.com*: robots.txt disallows its feed.
- **Zero events from a source is a failure** unless `may_be_empty` is set.
  Cargo redesigned its site and the old scraper reported "ok, 0 events".
- **Etag covers the events only**, so an unchanged snapshot is not downloaded
  again. As a result the app's "updated ... ago" shows the last *change*, not
  the last check; the manifest's `generated_at` has the latter.
- **`venues.yaml` overrides source coordinates.** Ticketmaster places Club
  Underground over a mile from its street address.
- **Visit Reno Tahoe uses 12:00 noon to mean "no time given"**, so noon there
  is treated as estimated.
- **`verify_snapshot.py` refuses to publish an empty snapshot.** Blanking every
  phone is worse than serving yesterday's data.

## How events are presented

The rules live in `ios/Nearby/Browse/Browse.swift` as pure functions, tested in
`ios/NearbyTests`. They exist because of what the real feed looks like:

- **One row per show, not per date.** 790 events were 395 shows; one magician
  had 48 rows. A row is the next date plus "+47 more dates".
- **One pin per venue, clustered by zoom.** 790 events sat on 82 spots, up to
  108 on one, so only the top pin could be tapped.
- **A listing over 18 hours long is a run** (`Event.isRun`), such as "Dec 5 - 31".
  It is never "on now" after its opening and never sets off an arrival alert,
  because the source gives no nightly times.
- **The default radius is 50 miles.** 25 left out South Lake Tahoe, which is
  about half the feed.
- **Outside the region, radius and distances are ignored** (`Browse.origin`), so
  someone browsing from elsewhere, App Review included, still sees events.

## Adding a venue

Most small venues run WordPress + The Events Calendar. Check
`https://THEIR-SITE.com/wp-json/tribe/events/v1/events` — if it returns JSON,
it is a config block in `pipeline/config.yaml` with `type: tribe_events`, no
code. Include `fallback_venue` coordinates: single-venue sites often omit geo
on individual events, and events without coordinates get dropped.

Otherwise copy `sources/cargo_reno.py` and register the type in `nearby/cli.py`.

## Gotchas

- **Never add an `info:` block to the `Nearby` target in `project.yml`.** That
  key does not point XcodeGen at a plist, it makes XcodeGen *generate* one at
  that path, overwriting the hand-written file. It silently destroyed both
  `NSLocation*UsageDescription` strings, `UIBackgroundModes`,
  `BGTaskSchedulerPermittedIdentifiers` and `ITSAppUsesNonExemptEncryption` on
  the first `xcodegen generate` — **and the build still succeeded**, because
  none of it is checked at compile time. The symptom is a launch-time crash on
  the first location request. `INFOPLIST_FILE` in `settings` is what wires the
  checked-in plist up. After any `xcodegen generate`, `git diff
  ios/Nearby/Info.plist` should be empty.
- `ios/Nearby.xcodeproj` is generated and gitignored. Edit `project.yml`; a
  hand edit to the pbxproj is lost on the next generate.
- GitHub disables workflows containing `schedule` after **60 days of repository
  inactivity**, and a commit does not turn them back on. That is why the build
  has no `schedule` and `backup-schedule.yml` is a separate file.
- Geofences do not fire reliably in the iOS Simulator — region monitoring needs
  real cell/Wi-Fi movement. Test arrival alerts on a physical device.
- `.gitattributes` forces `eol=lf`. This repo is authored on Windows but built
  on macOS and Linux.
