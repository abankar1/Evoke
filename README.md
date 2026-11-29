# Evoke: Reminders & Timers

A reminders and timers app for iPhone and iPad (iOS 26.1 and later). To use it, build it and run it on your iPhone from Xcode, as described under [Build the app](#build-the-app).

## What's here

| Path | What it is |
|---|---|
| `Packages/EvokeCore/` | The scheduling engine: repeat rules, alert planning, timers, checklists and backups. Plain Swift with no UI, so it can be tested on the Mac. |
| `App/` | The iOS app. `Model/` holds the SwiftData store, `Scheduling/` turns reminders into notifications and alarms, and `Features/` has the screens. Sounds are in `App/Resources/Sounds/`. |
| `Widgets/` | Widget extension: Live Activities and the Up Next widget. |
| `NotificationContent/` | Notification extension: the tappable checklist in an expanded notification. |
| `Shared/` | Code compiled into both the app and the widget, such as the alarm metadata and Live Activity buttons. |
| `Tools/` | `generate-sounds.sh` rebuilds the sound library from scratch, and `AppIcon/` draws the app icon. |
| `docs/alarmkit-lab.md` | What's been measured about AlarmKit, and what still needs an iPhone. |
| `docs/iphone-test-list.md` | What to try on a real iPhone, and what should happen. |
| `docs/privacy-policy.md` | The privacy policy, also shown in the app under Settings. |
| `project.yml` | The source of truth for the Xcode project. |

`Evoke.xcodeproj` and the `Info.plist` and `.entitlements` files are generated from `project.yml`, so edit that file rather than the generated ones, and rerun `xcodegen generate` after changing it or adding source files.

## Build the app

You need Xcode with the iOS platform installed, and XcodeGen:

```bash
brew install xcodegen
```

Then generate the project and open it:

```bash
xcodegen generate
```

```bash
open Evoke.xcodeproj
```

To run on your iPhone, add your Apple ID in Xcode under Settings > Accounts and open the project in Xcode once, which loads your teams. A free Personal Team's ID isn't shown in Xcode, so read it from here:

```bash
defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier
```

Then put it in `Config/Local.xcconfig`. That file isn't committed, and it survives regenerating the project:

```
DEVELOPMENT_TEAM = ABCDE12345
```

The first time, the iPhone needs Developer Mode on, and you have to trust your profile under Settings > General > VPN & Device Management before the app will open. With a free Apple ID the install stops opening after 7 days, so reinstall it from Xcode.

Alarms have to be tested on a real iPhone, because the iOS 27 Simulator refuses AlarmKit. Debug builds have an AlarmKit Lab under Settings for that; see [docs/alarmkit-lab.md](docs/alarmkit-lab.md).

## Test the app

Debug builds also have a Schedule screen under Settings, which shows what the planner wants next to what iOS actually holds, and can add a sample reminder that nags every minute.

```bash
xcodebuild test -scheme Evoke -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

## Test the engine

With Xcode installed, from `Packages/EvokeCore`:

```bash
swift test
```

With only Command Line Tools there's no XCTest, and the default build system doesn't find the macro plugin that Swift Testing needs, so pass both explicitly:

```bash
swift test --disable-xctest -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Rebuild the sounds

The library is generated, not recorded, so everything in it is original. This takes about 10 seconds and gives byte-identical output:

```bash
Tools/generate-sounds.sh
```

## License

MIT, so anyone may use, change and share the code as long as the copyright notice stays with it. See [LICENSE](LICENSE).
