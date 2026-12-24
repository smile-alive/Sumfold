<div align="center">

<img src="docs/images/icon.png" width="128" alt="Sumfold 图标">

# Sumfold

**Mac、iPhone 和 iPad 上的纯文本金额计算器。**

一行写一笔，结果实时显示在右边，账单自动合计。每份账单都是你选的文件夹里的一个文本文件。

![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)
![iOS 27.1+](https://img.shields.io/badge/iOS-27.1%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

[English](README.md) | 简体中文

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-zh-dark.png">
  <img src="docs/images/mac-zh.png" width="840" alt="Mac 上的 Sumfold：三个文件夹，账单按日期分组，右边是分三段的「东京旅行」账单，混用人民币、日元和欧元，每段小计换算成人民币，账单合计 20,772.73 CNY">
</picture>

<img src="docs/images/ios-list-zh.png" width="260" alt="iPhone 上的全部账单，按日期分组，每份账单右边是合计">&nbsp;&nbsp;<img src="docs/images/ios-bill-zh.png" width="260" alt="iPhone 上的「里斯本周末」账单，一行里人民币加欧元，小计换算成欧元">&nbsp;&nbsp;<img src="docs/images/ios-edit-zh.png" width="260" alt="在 iPhone 上编辑：「午饭 €12」这一行报错「无法识别「午饭」」，键盘上方是币种、in、运算符和 sum 按键">

</div>

## 一份账单长什么样

```text
# 东京旅行
// 12 月 20 日到 27 日，两个人
人数 = 2                                          2

# 交通
机票 = ¥4300 * 人数 // 往返                       8,600.00 CNY
铁路 = 2.965万 日元 * 人数 // JR Pass 7 日券      59,300 JPY
交通合计 = sum in 人民币                          11,049.84 CNY

# 住宿
酒店 = 1.85万 円 * 7                              129,500 JPY
税 = 酒店 * 10%                                   12,950 JPY
住宿合计 = sum in 人民币                          5,885.00 CNY

# 日常
餐饮 = 4200 日元 * 7 * 人数                       58,800 JPY
博物馆 = 2100 JPY * 3 * 人数                      12,600 JPY
流量卡 = €19 in 人民币 // 10 GB 流量              137.00 CNY
礼物 = ¥400 + 8500 日元                           751.16 CNY
日常合计 = sum in 人民币                          3,837.89 CNY
```

- 第一行是标题，也是账单的名字。每个 `#` 行开始新的一段。
- `//` 后面是注释。`名字 = 值` 定义变量，比如 `人数`，后面的行可以直接用。
- `2.965万` 是 29,650，`酒店 * 10%` 取酒店那一行的 10%。
- `¥`、`日元`、`円`、`JPY`、`€` 都是币种。一行里可以混用不同币种：`¥400 + 8500 日元` 先把日元换成人民币，得到 751.16 CNY。
- `in` 把值换算成另一种币种：`€19 in 人民币` 是 137.00 CNY。
- `sum` 把上面的行加起来，往上直到这一段的标题，币种不同时先换算。

这份账单底部的合计是 20,772.73 CNY。合计把每个金额行加起来，不算 `sum` 行，所以正好等于三段小计之和。

## 为什么用 Sumfold

- **规则严格。** 一个概念只有一种写法，关键字只有 `sum` 和 `in`。算不出的行在旁边显示报错，不猜意思。注释永远不影响结果。
- **货币换算。** 币种可以写成 `$`、`€`、`¥`、`HK$` 这样的符号，也可以写币种代码或中英文名称。Sumfold 用十进制计算汇率换算结果。
- **纯文件。** 一份账单是一个 UTF-8 编码的 `.sumfold` 文件，只存你写的原文。资料库就是一个文件夹，里面的子文件夹就是 Sumfold 的文件夹。没有数据库，在访达、「文件」App 或同步工具里做的改动，Sumfold 里都能看到。

## 功能

### 计算

- 一行里可以用变量、`+ - * /`、括号、`$80 * 15%` 这样的百分比，以及 `2k`、`3.5万` 这样的数量级。
- `in` 换算整个算式：`$5 + ¥100 in CNY`。
- 账单的合计是所有金额行之和，不算 `sum` 行，所以小计不会重复计入。
- 「整理格式」在运算符两边加空格，把 `in` 写成小写。Mac 上默认按 `Ctrl+I` 整理，也可以在设置里打开「自动整理格式」，按回车时整理刚写完的一行。

### 汇率

- **法币。** Sumfold 内置了 2026 年 12 月 10 日的汇率。要更新法币汇率，在「设置」的「汇率」页填入 [Open Exchange Rates](https://openexchangerates.org/signup/free) 的 App ID。
- **虚拟货币。** 在同一页填入 [CoinMarketCap Basic](https://coinmarketcap.com/api/pricing/) 的 API Key，即可换算 BTC、ETH、USDT、USDC、SOL、BNB、XRP 和 DOGE，例如 `1 以太坊 in 人民币`、`100 USDT in BTC`。数据由 [CoinMarketCap.com](https://coinmarketcap.com/) 提供。
- 两个密钥分别保存在本机钥匙串里。打开或切回 Sumfold 时，应用分别检查两份缓存，只有缓存缺失、损坏或已满一小时才请求对应的服务。可以单独点「立即更新」。离线时沿用上次成功取到的汇率。

### Mac

- 窗口和备忘录一样分三栏：文件夹、账单列表或画廊、编辑区。
- 账单可以按编辑日期、创建日期、标题或金额排序，可以按日期分组，也可以搜索所有账单。
- 可以新建、重命名、移动、删除账单和文件夹，导入和导出 `.sumfold` 文件。
- 开启「在菜单栏中显示」时，按 `Cmd+Q` 收起到菜单栏，点图标恢复主窗口，右键可新建账单或退出。关闭这项设置后，`Cmd+Q` 直接退出。
- 编辑和拷贝命令的快捷键可以自定义，还能设一个全局热键来显示或隐藏 Sumfold。
- 设置里可以改小数位数、换算币种、主题和编辑区字号。

### iPhone 和 iPad

- iPhone 和 iPad 版的资料库格式和计算规则都和 Mac 版一样。
- 默认资料库在「文件」App 的 Sumfold 文件夹里，也可以在设置里换成别的文件夹。
- 键盘上方有一排按键：币种、`in`、运算符和 `sum`。
- 左滑删除账单，点「撤销」或摇一摇就能恢复。
- 在 iPhone Duo 的内屏上，左边是文件夹和账单列表，右边是编辑区。
- 在 iPad 上，窗口够宽时和 Mac 一样分三栏。常用命令可以从菜单栏或用外接键盘的快捷键执行。
- 旁白逐行朗读账单和每行的结果，编辑区跟随系统字号。

默认跟随系统语言。可以在每台设备的「设置 > 通用 > 语言」里选择英文、简体中文或繁体中文。界面立即切换，Mac 的系统菜单在退出并重新打开 Sumfold 后更新。

## 安装

Sumfold 没有上架 App Store，需要用 Xcode 构建。

需要 Xcode 27、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`），以及一个 Apple Development 证书。免费 Apple ID 也可以。

```sh
git clone https://github.com/smile-alive/Sumfold.git
cd Sumfold
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

在 `Config/Local.xcconfig` 里填上你的 Team ID。Team ID 是 Apple Development 证书的 OU 字段，用下面的命令查看：

```sh
security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
```

### Mac

```sh
make run
```

`make run` 构建 app，退出正在运行的 Sumfold，再从 `build/` 启动新构建的版本。想长期使用，把 `build/DerivedData.noindex/Build/Products/Debug/Sumfold.app` 拷到「应用程序」文件夹。

`make dmg` 把 Release 版打包成 `build/Sumfold-<version>.dmg`，需要 Python 3.11 或更高版本。app 用的是开发签名，没有公证，别的 Mac 下载后会被 Gatekeeper 拦下。

### iPhone 和 iPad

```sh
make device DEVICE=<udid>
```

- `DEVICE` 是 `xcrun devicectl list devices` 显示的 UDID。
- 用免费 Apple ID 签名的 app 7 天后失效，再运行一次 `make device` 重新安装。
- 第一次打开前，在「设置」>「通用」>「VPN 与设备管理」里信任你的开发者证书。

只想在模拟器里试用，运行 `make run-ios IOS_SIM="<模拟器名称>"`，不需要 Team ID。模拟器名称用 `xcrun simctl list devices` 查看。

## 开发

`Sumfold.xcodeproj` 由 `project.yml` 生成，不提交到仓库。

```sh
make generate    # 生成 Xcode 工程
make test        # 运行计算引擎和资料库的单元测试
make lint        # 检查格式和 lint 规则
make check       # lint、测试、性能预算和两个 app 的构建
make help        # 列出所有命令
```

| 路径 | 内容 |
| --- | --- |
| `Packages/SumfoldEngine` | `SumfoldEngine`：解析和计算。`SumfoldLibrary`：账单文件、资料库文件夹、汇率 |
| `Shared` | 两个 app 共用的代码：资料库和汇率模型、设置、本地化字符串、app 图标 |
| `macOS` | Mac app |
| `iOS` | iPhone 和 iPad app |
| `iOSTests` | 资料库模型的单元测试，用 `make test-ios` 在模拟器里运行 |
| `iOSUITests` | iPhone 界面冒烟测试，同一条命令运行 |
| `docs/guide.md` | 使用说明 |
| `docs/rules.md` | 计算规则，第 13 节的每个用例都由测试校验 |
| `docs/prd.md` | 产品需求 |

## 许可证

Sumfold 自己的代码采用 [MIT 许可证](LICENSE)。

- 内置汇率（`Packages/SumfoldEngine/Sources/SumfoldLibrary/BuiltInRates.json`）和 `Packages/SumfoldEngine/Tests/SumfoldEngineTests/Fixtures` 里的两个汇率文件，是 [Open Exchange Rates](https://openexchangerates.org) 数据的快照。这些文件不在 MIT 许可证范围内，适用 [Open Exchange Rates 的条款](https://openexchangerates.org/terms)。
- `.agents/skills/swiftui-pro` 复制自 [SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill)，MIT 许可证，Copyright (c) 2026 Paul Hudson。

截图使用示例账单和内置汇率。
