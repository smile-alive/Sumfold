<div align="center">

<img src="docs/images/icon.png" width="128" alt="Sumfold 图标">

# Sumfold

**原生的 Mac、iPhone 和 iPad 纯文本金额计算器。**

一行一笔，多币种混算，自动合计。

![macOS 27+](https://img.shields.io/badge/macOS-27%2B-black?logo=apple)
![iOS 27.1+](https://img.shields.io/badge/iOS-27.1%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
[![License: MIT](https://img.shields.io/badge/License-MIT-green)](LICENSE)

[English](README.md) | 简体中文

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mac-zh-dark.png">
  <img src="docs/images/mac-zh.png" width="840" alt="Mac 上的「东京旅行」账单，混用人民币、日元和欧元，合计 20,772.73 CNY">
</picture>

<img src="docs/images/ios-edit-zh.png" height="450" alt="在 iPhone 上编辑账单">&nbsp;&nbsp;<img src="docs/images/ipad-zh.png" height="450" alt="iPad 上的三栏布局">

</div>

## 语法

| 用途 | 写法 | 结果 |
| --- | --- | --- |
| 变量 | `人数 = 2` | 2 |
| 计算 | `机票 = ¥4300 * 人数` | 8,600.00 CNY |
| 数量级 | `酒店 = 1.85万 円 * 7` | 129,500 JPY |
| 百分比 | `税 = 酒店 * 10%` | 12,950 JPY |
| 混合币种 | `¥400 + 8500 日元` | 751.16 CNY |
| 换算 | `€19 in 人民币` | 137.00 CNY |
| 小计 | `sum in 人民币` | 本段合计，换算成人民币 |
| 标题、注释 | `# 交通`、`// 往返` | |

完整规则见[计算规则](docs/rules.md)。

## 功能

### 计算

- 币种可写符号、代码或中英文名称
- 金额和汇率使用十进制计算
- 账单自动合计，小计不重复计入
- 算不出的行直接报错，不猜测
- 整理格式，Mac 上可在回车时自动整理

### 汇率

- 内置 2026 年 12 月 10 日的法币汇率，离线可用
- 填入 [Open Exchange Rates](https://openexchangerates.org/signup/free) App ID 后更新法币汇率
- 填入 [CoinMarketCap Basic](https://coinmarketcap.com/api/pricing/) API Key 后换算 BTC、ETH、USDT、USDC、SOL、BNB、XRP 和 DOGE
- 打开或切回 app 时更新，最多每小时一次，也可手动更新
- 密钥保存在本机钥匙串

虚拟货币数据由 [CoinMarketCap.com](https://coinmarketcap.com/) 提供。

### 账单

- 一份账单就是一个 `.sumfold` 纯文本文件，资料库就是一个文件夹
- 资料库可放在 iCloud 云盘，多设备同步
- 文件夹、搜索、排序、按日期分组，列表和画廊视图
- 导入和导出

### Mac

- 菜单栏常驻，全局热键显示或隐藏
- 自定义快捷键
- 浅色和深色主题

### iPhone 和 iPad

- 键盘上方的币种、`in`、运算符和 `sum` 按键
- 左滑删除，点「撤销」或摇一摇恢复
- 适配 iPad 三栏和 iPhone Duo 内屏双栏
- iPad 菜单栏和外接键盘快捷键
- 旁白和动态字体，文字最多放大到约 2 倍

界面支持英文、简体中文和繁体中文。

## 安装

Sumfold 未上架 App Store，需要自行构建安装。

环境要求：

- Xcode 27
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Apple Development 证书，支持免费 Apple ID

```sh
git clone https://github.com/smile-alive/Sumfold.git
cd Sumfold
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

在 `Config/Local.xcconfig` 中填入 Team ID，即下面命令输出的 OU 字段：

```sh
security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
```

### Mac

```sh
make run    # 构建并运行，会退出正在运行的 Sumfold
make dmg    # 打包到 build/Sumfold-<version>.dmg，需要 Python 3.11+
```

- 长期使用时，把 `build/DerivedData.noindex/Build/Products/Debug/Sumfold.app` 拷到「应用程序」
- DMG 使用开发签名，未经公证，在其他 Mac 上会被 Gatekeeper 拦截

### iPhone 和 iPad

```sh
make device DEVICE=<udid>
```

- `DEVICE`：设备 UDID，通过 `xcrun devicectl list devices` 查看
- 首次打开前，在「设置」>「通用」>「VPN 与设备管理」中信任开发者证书
- 免费 Apple ID 的签名有效期为 7 天，到期后重新运行 `make device`

在模拟器中运行不需要 Team ID：`make run-ios IOS_SIM="<模拟器名称>"`。

## 开发

`Sumfold.xcodeproj` 由 `project.yml` 生成，不纳入版本控制。

```sh
make generate    # 生成工程
make test        # 运行计算引擎和资料库的单元测试
make test-ios    # 在模拟器上运行 iOS 测试
make lint        # 检查代码格式和 lint 规则
make check       # lint、测试、性能预算和两个 app 的构建
make screenshots # 用 Samples 重拍 README 里的 iPhone 和 iPad 截图
make help        # 列出全部命令
```

| 路径 | 内容 |
| --- | --- |
| `Packages/SumfoldEngine` | `SumfoldEngine`：解析和计算。`SumfoldLibrary`：账单文件、资料库、汇率 |
| `Shared` | 两个 app 共用的模型、设置、本地化和图标 |
| `macOS` | Mac app |
| `iOS` | iPhone 和 iPad app |
| `iOSTests` | 资料库模型的单元测试 |
| `iOSUITests` | iPhone 界面冒烟测试 |
| `iOSScreenshots` | README 截图脚本（XCUITest） |
| `Samples` | 截图用的示例账单 |
| `docs/guide.md` | 使用说明 |
| `docs/rules.md` | 计算规则，第 13 节的用例由测试校验 |
| `docs/prd.md` | 产品需求 |

## 许可证

Sumfold 的代码使用 [MIT 许可证](LICENSE)，以下内容除外：

- 内置汇率（`Packages/SumfoldEngine/Sources/SumfoldLibrary/BuiltInRates.json`）和 `Packages/SumfoldEngine/Tests/SumfoldEngineTests/Fixtures` 中的两个汇率文件：[Open Exchange Rates](https://openexchangerates.org) 的数据快照，适用其[条款](https://openexchangerates.org/terms)。
- `.agents/skills/swiftui-pro`：来自 [SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill)，MIT 许可证，Copyright (c) 2026 Paul Hudson。

截图使用示例账单和内置汇率。
