<div align="center">

<img src="docs/images/icon.png" width="128" alt="Sumfold app icon">

# Sumfold

**A plain-text money calculator for Mac, iPhone and iPad.**

Write one amount per line. Sumfold shows each line's result beside it and totals the bill. Every bill is a text file in a folder you choose.

![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)
![iOS 27.1+](https://img.shields.io/badge/iOS-27.1%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

English | [简体中文](README.zh-CN.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-en-dark.png">
  <img src="docs/images/mac-en.png" width="840" alt="Sumfold on the Mac: three folders, bills grouped by date, and a Tokyo Trip bill in three sections that mixes USD, JPY and EUR, with each section's sum converted to USD and a bill total of 3,102.91 USD">
</picture>

<img src="docs/images/ios-list-en.png" width="260" alt="All Bills on iPhone, grouped by date, with each bill's total">&nbsp;&nbsp;<img src="docs/images/ios-bill-en.png" width="260" alt="A Lisbon Weekend bill on iPhone that adds dollars and euros in one line and converts the sum to EUR">&nbsp;&nbsp;<img src="docs/images/ios-edit-en.png" width="260" alt="Editing on iPhone: the line lunch €12 shows the error Unknown lunch, and the currency, in, operator and sum keys sit above the keyboard">

</div>

## A sample bill

```text
# Tokyo Trip
// Dec 20 to 27, two travelers
travelers = 2                                         2

# Getting there
flights = $640 * travelers // round trip              1,280.00 USD
rail = 29.65k JPY * travelers // JR Pass, 7 days      59,300 JPY
getting_there = sum in USD                            1,646.85 USD

# Staying
hotel = 18.5k yen * 7                                 129,500 JPY
tax = hotel * 10%                                     12,950 JPY
staying = sum in USD                                  881.25 USD

# Day to day
meals = 4.2k JPY * 7 * travelers                      58,800 JPY
museums = 2100 JPY * 3 * travelers                    12,600 JPY
esim = €19 in USD // 10 GB data                       20.52 USD
gifts = $60 + 8500 JPY                                112.58 USD
day_to_day = sum in USD                               574.81 USD
```

- The first line is a title and names the bill. Each `#` line starts a new section.
- `//` starts a comment. `name = value` defines a variable, such as `travelers`, that later lines can use.
- `29.65k` is 29,650, and `hotel * 10%` takes 10 percent of the hotel line.
- `$`, `JPY`, `yen` and `€` are all currencies. One line can mix them: `$60 + 8500 JPY` converts the yen and gives 112.58 USD.
- `in` converts a value to another currency: `€19 in USD` is 20.52 USD.
- `sum` adds up the lines above it, back to the section's heading, and converts them to one currency first.

The total at the bottom of the bill is 3,102.91 USD. It adds every amount line and skips the `sum` lines, so it equals the three section sums.

## Why Sumfold

- **Strict rules.** Each idea has one way to write it, and the only keywords are `sum` and `in`. When a line can't be calculated, Sumfold shows an error next to it and does not guess. Comments never change a result.
- **Currency conversion.** Use a symbol such as `$`, `€`, `¥` or `HK$`, a currency code, or an English or Chinese name. Sumfold uses decimal arithmetic for conversions.
- **Plain files.** A bill is a UTF-8 `.sumfold` file that holds only what you typed. Your library is a folder, and its subfolders are Sumfold's folders. There is no database, so changes made in Finder, the Files app or a sync tool show up in Sumfold.

## Features

### Calculation

- A line can use variables, `+ - * /`, parentheses, percentages such as `$80 * 15%`, and magnitudes such as `2k` and `3.5万`.
- `in` converts a whole expression: `$5 + ¥100 in CNY`.
- A bill's total adds every amount line and skips `sum` lines, so a subtotal never counts twice.
- Format Bill sets the spaces around operators and lowercases `in`. On the Mac, `Ctrl+I` runs it by default, and a setting runs it on each line when you press Return.

### Exchange rates

- **Fiat currencies.** Sumfold includes rates dated December 10, 2026. To update them, enter an [Open Exchange Rates](https://openexchangerates.org/signup/free) App ID in Settings > Exchange Rates.
- **Cryptocurrencies.** Enter a [CoinMarketCap Basic](https://coinmarketcap.com/api/pricing/) API Key in the same tab to convert BTC, ETH, USDT, USDC, SOL, BNB, XRP and DOGE. Try `1 ETH in USD` or `100 USDT in BTC`. Data provided by [CoinMarketCap.com](https://coinmarketcap.com/).
- Each device stores the two credentials separately in Keychain. When you open or return to Sumfold, it requests rates from each configured provider only if its cache is missing, invalid or at least an hour old. You can refresh either provider manually. The last successful rates remain available offline.

### Mac

- The window has three columns like Notes: folders, the bill list or gallery, and the editor.
- You can sort bills by date edited, date created, title or amount, group them by date, and search all bills.
- You can create, rename, move and delete bills and folders, and import or export `.sumfold` files.
- With Show in Menu Bar enabled, press `Cmd+Q` to close all windows and keep Sumfold in the menu bar. Click the icon to reopen the main window, or right-click to start a bill or quit. With the setting off, `Cmd+Q` quits Sumfold.
- You can change the keyboard shortcuts for editing and copy commands, and set a global hotkey that shows or hides Sumfold.
- Settings cover decimal places, conversion currency, theme and editor font size.

### iPhone and iPad

- The iPhone and iPad app uses the same library format and calculation rules as the Mac app.
- The default library is in Sumfold's folder in the Files app. You can pick another folder in Settings.
- A row above the keyboard has currency, `in`, operator and `sum` keys.
- Swipe to delete a bill, then tap Undo or shake to bring it back.
- On the inner display of iPhone Duo, the folders and bill list sit on the left and the editor on the right.
- On iPad, wide windows have the same three columns as the Mac. The menu bar and a hardware keyboard have shortcuts for common commands.
- VoiceOver reads a bill line by line with each result, and the editor follows Dynamic Type.

Sumfold follows the system language by default. Choose English, Simplified Chinese or Traditional Chinese in Settings > General > Language on each device. On Mac, reopen Sumfold to update the system menus.

## Install

Sumfold is not on the App Store. Build it with Xcode.

You need Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), and an Apple Development certificate. A free Apple ID works.

```sh
git clone https://github.com/smile-alive/Sumfold.git
cd Sumfold
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

Put your Team ID in `Config/Local.xcconfig`. The Team ID is the OU field of your Apple Development certificate, which this command prints:

```sh
security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
```

### Mac

```sh
make run
```

`make run` builds the app, quits any running Sumfold, and launches the new build from `build/`. To keep it, copy `build/DerivedData.noindex/Build/Products/Debug/Sumfold.app` to `/Applications`.

`make dmg` packs a Release build into `build/Sumfold-<version>.dmg`. It needs Python 3.11 or later. The app is signed for development and not notarized, so Gatekeeper blocks a downloaded copy on other Macs.

### iPhone and iPad

```sh
make device DEVICE=<udid>
```

- `DEVICE` is the UDID shown by `xcrun devicectl list devices`.
- Apps signed with a free Apple ID expire after 7 days. Run `make device` again to reinstall.
- On first launch, trust your developer certificate in Settings > General > VPN & Device Management.

To try it in the simulator instead, run `make run-ios IOS_SIM="<simulator name>"`, which needs no Team ID. `xcrun simctl list devices` lists the simulator names.

## Development

`Sumfold.xcodeproj` is generated from `project.yml` and is not checked in.

```sh
make generate    # generate the Xcode project
make test        # run the engine and library unit tests
make lint        # check formatting and lint rules
make check       # lint, tests, timing budgets, and both app builds
make help        # list all commands
```

| Path | Contents |
| --- | --- |
| `Packages/SumfoldEngine` | `SumfoldEngine`: parsing and calculation. `SumfoldLibrary`: bill files, the library folder, exchange rates |
| `Shared` | Code used by both apps: library and rates models, settings, localized strings, app icon |
| `macOS` | Mac app |
| `iOS` | iPhone and iPad app |
| `iOSTests` | Library model unit tests, run in the simulator with `make test-ios` |
| `iOSUITests` | iPhone UI smoke tests, run by the same command |
| `docs/guide.md` | User guide |
| `docs/rules.md` | Calculation rules. The tests check every example in section 13 |
| `docs/prd.md` | Product requirements |

The documents in `docs` are in Chinese.

## License

Sumfold's own code is under the [MIT License](LICENSE).

- The built-in rates (`Packages/SumfoldEngine/Sources/SumfoldLibrary/BuiltInRates.json`) and the two rate files in `Packages/SumfoldEngine/Tests/SumfoldEngineTests/Fixtures` are snapshots of data from [Open Exchange Rates](https://openexchangerates.org). The MIT License does not cover them. The [Open Exchange Rates terms](https://openexchangerates.org/terms) apply to them.
- `.agents/skills/swiftui-pro` is a copy of [SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill), MIT License, Copyright (c) 2026 Paul Hudson.

Screenshots use sample bills and the built-in rates.
