<p align="center">
  <img src="website/assets/icon.png" width="96" height="96" alt="Den app icon">
</p>

<h1 align="center">Den — Focus Timer</h1>

<p align="center">
  A calm focus timer for iPhone. A tiny pixel friend keeps you company on a retro LCD screen.
  <br>
  <a href="https://den.noky.dev/">Website</a>
  ·
  <a href="https://den.noky.dev/privacy">Privacy</a>
  ·
  <a href="https://github.com/nvlznn/den/releases">Releases</a>
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6819673877"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us" height="48" alt="Download on the App Store"></a>
</p>

<p align="center">
  <img src="website/assets/screens/01-focus-with-a-friend.png" width="200" alt="Focus with a friend">
  <img src="website/assets/screens/02-hatch-a-surprise.png" width="200" alt="Hatch a surprise">
  <img src="website/assets/screens/03-stopwatch-or-countdown.png" width="200" alt="Stopwatch or countdown">
  <img src="website/assets/screens/04-study-rooms.png" width="200" alt="Study rooms">
</p>

<p align="center">
  <img src="website/assets/screens/05-collect-17-friends.png" width="200" alt="Collect 17 friends">
  <img src="website/assets/screens/06-your-focus-at-a-glance.png" width="200" alt="Your focus at a glance">
  <img src="website/assets/screens/07-share-your-day.png" width="200" alt="Share your day">
  <img src="website/assets/screens/08-widgets.png" width="200" alt="Home Screen widgets">
</p>

## Features

- **Stopwatch or countdown.** Start a session in one tap. Pause anytime, and the Live Activity keeps time on the Lock Screen.
- **Hatch eggs, collect friends.** Every 5 hours of focus is a level. Eggs hatch on a level-up into one of 17 pixel characters.
- **Focus with friends.** Add friends by ID or QR code, see their day and week, and focus together in study rooms.
- **Share your focus.** Turn any day, week or month, a hatch or a level-up into a 9:16 image and save it to Photos.
- **Statistics and records.** A calendar heatmap for each day, week and month, plus focus time by tag and an editable record list.
- **Widgets and iCloud sync.** Home and Lock Screen widgets. Records sync privately across your devices.
- **No streaks, no pressure.** No sign-up, no ads, no tracking.

## Privacy

Focus records, tags and characters stay on the device and in your own private iCloud database. Friends, study rooms and the community focus total use Apple's public CloudKit database; the policy lists exactly what each one shares. Den has no ads and no third-party analytics. Read the full policy at [den.noky.dev/privacy](https://den.noky.dev/privacy).

## Built with

SwiftUI · SwiftData · CloudKit · StoreKit 2 · ActivityKit · WidgetKit · Swift 6 strict concurrency · iOS 17+

### Architecture

Dependencies point inward only. `scripts/check` enforces this, along with the other project rules.

| Layer | Folder | Holds |
| --- | --- | --- |
| Domain | `Den/Core` | Pure rules: timer, levels, statistics, day boundaries, characters, friends and rooms. Foundation and Observation only. |
| Data | `Den/Models` | SwiftData models. |
| Application | `Den/Application` | One use case or store per file. It reaches the outside world only through the ports it owns. |
| Adapters | `Den/Views`, `Den/Pet`, `Den/System`, `Den/Social`, `Den/Community`, `Den/Purchases`, `Den/LiveActivity`, `Den/Widget` | SwiftUI screens, widget snapshots and the CloudKit, StoreKit, Photos and notification implementations of the ports. |
| Extension | `DenLiveActivity` | The Home Screen widget and the Live Activity. |
| Composition root | `Den/DenApp.swift` | The only place that builds the concrete implementations and wires them together. |

## Development

Requires the newest Xcode and an iPhone simulator.

| Command | What it does |
| --- | --- |
| `scripts/check` | Layer rules, lints, the whole test suite and coverage floors. Done means this passes. |
| `scripts/check-mac` | Runs the tests on the Mac ("Designed for iPad") and records the result on the commit. |
| `scripts/merge` | Run on a branch tip: runs GitHub CI and the Mac tests, then fast-forwards `main` only if both pass. |
| `scripts/sprite-snapshots` | Regenerates the character sprites the website and the App Store pictures use, from `Den/Pet`. |

Tests use in-memory fakes for every port, so they never touch iCloud, StoreKit or Photos. `ScreensOpenTests` opens every screen with empty, demo and extreme data and saves screenshots to `screenshots/`.

### More

- [Apple service setup](docs/apple-services-setup.md): StoreKit products, CloudKit schema and the Production deploy.
- [Website](website/README.md): the static site at den.noky.dev.
- [Character sheet](previews/characters.png): every character and egg frame. The pixel source is `Den/Pet/PetSprites.swift`.

## Support

Questions or problems: [support@noky.dev](mailto:support@noky.dev)

© 2026 Noky. All rights reserved.
