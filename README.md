<div align="center">

<img src="docs/images/icon.png" width="128" alt="Sumfold app icon">

# Sumfold

**A native plain-text money calculator for Mac, iPhone and iPad.**

One amount per line, mixed currencies, automatic totals.

![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)
![iOS 27.1+](https://img.shields.io/badge/iOS-27.1%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

English | [简体中文](README.zh-CN.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-en-dark.png">
  <img src="docs/images/mac-en.png" width="840" alt="A Tokyo Trip bill on the Mac that mixes USD, JPY and EUR and totals 3,102.91 USD">
</picture>

<img src="docs/images/ios-edit-en.png" height="450" alt="Editing a bill on iPhone">&nbsp;&nbsp;<img src="docs/images/ipad-en.png" height="450" alt="Three-column layout on iPad">

</div>

## Syntax

| Use | Write | Result |
| --- | --- | --- |
| Variable | `travelers = 2` | 2 |
| Arithmetic | `flights = $640 * travelers` | 1,280.00 USD |
| Magnitude | `hotel = 18.5k yen * 7` | 129,500 JPY |
| Percentage | `tax = hotel * 10%` | 12,950 JPY |
| Mixed currencies | `$60 + 8500 JPY` | 112.58 USD |
| Conversion | `€19 in USD` | 20.52 USD |
| Subtotal | `sum in USD` | The section's sum in USD |
| Heading, comment | `# Getting there`, `// round trip` | |

See the [calculation rules](docs/rules.md) (Chinese) for the full syntax.

## Features

### Calculation

- Currencies written as symbols, codes, or English or Chinese names
- Decimal arithmetic for amounts and rates
- Automatic bill totals that never count a subtotal twice
- An error on any line that can't be calculated, never a guess
- Format Bill, with optional formatting on Return on the Mac

### Exchange rates

- Built-in fiat rates from December 10, 2026, available offline
- Updated fiat rates with an [Open Exchange Rates](https://openexchangerates.org/signup/free) App ID
- BTC, ETH, USDT, USDC, SOL, BNB, XRP and DOGE with a [CoinMarketCap Basic](https://coinmarketcap.com/api/pricing/) API Key
- Refresh when you open or return to the app, at most once an hour, or manually
- Keys stored in the device's Keychain

Cryptocurrency data provided by [CoinMarketCap.com](https://coinmarketcap.com/).

### Bills

- Each bill is a plain-text `.sumfold` file, and the library is a folder
- Sync across devices by keeping the library in iCloud Drive
- Folders, search, sorting, grouping by date, and list and gallery views
- Import and export

### Mac

- Menu bar icon, and a global hotkey to show or hide the app
- Custom keyboard shortcuts
- Light and dark themes

### iPhone and iPad

- Currency, `in`, operator and `sum` keys above the keyboard
- Swipe to delete, then tap Undo or shake to restore
- Three columns on iPad, two on the inner display of iPhone Duo
- iPad menu bar and hardware keyboard shortcuts
- VoiceOver, and Dynamic Type up to about twice the default size

Available in English, Simplified Chinese and Traditional Chinese.

## Install

Sumfold is not on the App Store and must be built from source.

Requirements:

- Xcode 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- An Apple Development certificate. A free Apple ID works.

```sh
git clone https://github.com/smile-alive/Sumfold.git
cd Sumfold
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Set your Team ID in `Config/Local.xcconfig`. It is the OU field printed by:

```sh
security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
```

### Mac

```sh
make run    # build and run, quitting any running Sumfold
make dmg    # package build/Sumfold-<version>.dmg; needs Python 3.11+
```

- To keep the app, copy `build/DerivedData.noindex/Build/Products/Debug/Sumfold.app` to `/Applications`.
- The DMG is signed for development and not notarized, so Gatekeeper blocks it on other Macs.

### iPhone and iPad

```sh
make device DEVICE=<udid>
```

- `DEVICE`: device UDID, listed by `xcrun devicectl list devices`.
- Before the first launch, trust the developer certificate in Settings > General > VPN & Device Management.
- Apps signed with a free Apple ID expire after 7 days. Run `make device` again to renew.

The simulator needs no Team ID: `make run-ios IOS_SIM="<simulator name>"`.

## Development

`Sumfold.xcodeproj` is generated from `project.yml` and is not checked in.

```sh
make generate    # generate the project
make test        # run the engine and library unit tests
make test-ios    # run the iOS tests in the simulator
make lint        # check formatting and lint rules
make check       # lint, tests, timing budgets, and both app builds
make screenshots # retake the iPhone and iPad README screenshots with Samples
make help        # list all commands
```

| Path | Contents |
| --- | --- |
| `Packages/SumfoldEngine` | `SumfoldEngine`: parsing and calculation. `SumfoldLibrary`: bill files, library, exchange rates |
| `Shared` | Models, settings, localization and icon shared by both apps |
| `macOS` | Mac app |
| `iOS` | iPhone and iPad app |
| `iOSTests` | Library model unit tests |
| `iOSUITests` | iPhone UI smoke tests |
| `iOSScreenshots` | README screenshot script (XCUITest) |
| `Samples` | Sample bills for screenshots |
| `docs/guide.md` | User guide (Chinese) |
| `docs/rules.md` | Calculation rules (Chinese). The tests check the examples in section 13 |
| `docs/prd.md` | Product requirements (Chinese) |

## License

Sumfold's code is under the [MIT License](LICENSE), except:

- The built-in rates (`Packages/SumfoldEngine/Sources/SumfoldLibrary/BuiltInRates.json`) and the two rate files in `Packages/SumfoldEngine/Tests/SumfoldEngineTests/Fixtures`: data snapshots from [Open Exchange Rates](https://openexchangerates.org), under its [terms](https://openexchangerates.org/terms).
- `.agents/skills/swiftui-pro`: from [SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill), MIT License, Copyright (c) 2026 Paul Hudson.

Screenshots use sample bills and the built-in rates.
