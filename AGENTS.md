# Sumfold

Mac、iPhone 和 iPad 上的纯文本金额计算器。一份账单是一个 `.sumfold` 文件，一行一个算式，结果实时显示在右边。

动手前先看：

- `docs/rules.md`：计算规则的唯一依据。代码、测试和其他文档与它冲突时，以它为准。
- `docs/prd.md`：界面、存储、设置和引擎实现的现状。行为变了，同一次把它也改掉。
- `docs/guide.md`：给用户看的说明。用户看得到的语法、报错、界面或设置变了，同一次也改掉。里面的例子没有自动测试，改完要自己核对。

## 不能破的约束

### 账单数据

- 账单只存算式原文，不存结果，不另建数据库。只打开不编辑时，文件字节不能变。
- 保存失败时留住编辑区里的文字并提示用户，不能丢掉文档。切换账单、移动、删除和退出前先等保存完成。
- 删除只走废纸篓。`trashItem` 失败就报错，不能改成永久删除。
- 不移动、不删除资料库以外的文件。
- 没下载到本机的 iCloud 账单不能在扫描时读取，否则断网时一份账单会卡住整个列表。
- 开发和测试用启动参数 `-LibraryRootPath <目录>` 指定资料库，不碰真实账单。

### 计算规则

- 算不出就报错，不猜意思，不悄悄算出另一个数。一个概念只有一种写法，不加别名。
- 注释永远不影响计算，由 `CommentInvariantTests` 校验。
- 整理格式不能改变任何一行的结果，由 `BillFormatterTests` 校验。
- 金额放不下时整体缩小，不截断。少一位就成了另一个数。

### 密钥

- 用户的汇率 API Key 只存钥匙串，不写进偏好设置、代码和日志。请求 URL 里含有 App ID，错误信息不保留原始的 `URLError`。
- 开发用的 Open Exchange Rates App ID 放在仓库根目录的 `.env`，不入库，不打印。

## 代码放哪里

| 位置 | 放什么 |
| --- | --- |
| `Packages/SumfoldCore` 的 `SumfoldCore` | 词法、解析、计算、汇率换算、显示格式和整理格式。不读写文件，不引用界面 |
| 同一个包的 `SumfoldLibrary` | 资料库扫描、账单读写、文件操作、目录监听、汇率请求和缓存、钥匙串。不引用界面 |
| `Shared/` | 两端共用的 `LibraryModel`、`RatesModel`、设置分组、语法高亮、图标和界面文字 |
| `macOS/` | Mac 的窗口、菜单、快捷键和 AppKit 编辑区 |
| `iOS/` | iPhone 和 iPad 的界面，按 `App`、`Library`、`Editor`、`Settings` 分文件夹 |
| `iOSTests/`、`iOSUITests/` | `LibraryModel` 和编辑区的单元测试，iPhone 主要流程的界面测试 |
| `iOSScreenshots/` | 重拍 README 截图的脚本 |
| `Samples/` | 示例账单，`en` 和 `zh` 用于重拍截图 |
| `docs/design/` | 设计稿 `design.pen` 和它用到的图片 |

- 不打开界面就能测的判断和计算，写进 `Packages/SumfoldCore` 并补测试。
- 引擎只给出错误类型和参数，文字由 app 本地化。
- 账单文件类型只在 `project.yml` 声明，扩展名要和 `Library.billExtension` 一致。

## 写法和容易踩的坑

### 改计算规则

按这个顺序，一次改完：

1. 改 `docs/rules.md` 的正文和第 13 节用例表。
2. 改 `Packages/SumfoldCore/Tests/SumfoldCoreTests/Fixtures/spec.json`，它和第 13 节一行对一行，顺序相同。
3. 增减用例时，同步 `FixtureTests.allCasesLoad` 里写死的用例数。
4. 改引擎，再核对 `docs/guide.md` 和 `docs/prd.md` 第 4 节。

更新内置汇率 `BuiltInRates.json` 后，要同步 `Fixtures/rates-builtin.json` 的法币报价，再核对第 13 节的例子。

### 文件和 iCloud

- 读写账单走 `Coordinated`。闭包里用传入的 URL，不能再发起协调，同一线程嵌套会死锁。
- iOS 的 `trashItem` 自己会协调，外面不能再包一层。
- 扫描故意不走文件协调，逐份协调会慢三倍多。
- 会改路径的操作都走 `LibraryModel`，由它更新打开的文档和选中项。

### 编辑区

- 两端都用 TextKit 2。在 `UITextView` 上读 `layoutManager` 会让它永久退回 TextKit 1。
- 输入法组字期间不改文本和文本属性，否则会打断输入。
- 更新结果时不重新加载文本，否则撤销历史会清空。
- iOS 的宽屏和窄屏共用 `iOS/App/RootView.swift` 里的一个分栏。拆成两套布局，切换时编辑区会重建，撤销历史和滚动位置都会丢。这一点没有自动测试，改完要手动核对。

### 布局和文字

- 高度由文字决定的内容，放进 `safeAreaInset` 或 `safeAreaBar` 前加 `.wholePointHeight()`。高度带小数时系统会反复重排，app 会卡死。
- Mac 侧栏不能比 `macOS/Sidebar.swift` 里的最小宽度更窄，否则工具栏会反复重排。
- 界面文字英文写在代码里，简体和繁体补进 `Shared/Localizable.xcstrings`。模型、AppKit 和 UIKit 里的字符串用 `String(appLocalized:)`，否则不跟随 app 内的语言设置。
- iOS 账单列表的行不能包 `Button`，否则选中变蓝底时文字不会变白。`.secondary` 在蓝底上也看不清，选中时次要文字用 `.primary`。`backgroundProminence` 在这个列表里不生效。

## 命令和验证

| 什么时候 | 跑什么 |
| --- | --- |
| 只改引擎或资料库，想快点看结果 | `make test` |
| 每次改完代码 | `make check`，包含 lint、包测试、性能测试和两端构建。格式问题用 `make format` 修 |
| 动了 `iOS/` 或 `Shared/` | 再跑 `make test-ui`，每一步的截图在 `build/ui-tests.xcresult` |
| 动了扫描、解析或计算 | 看 `make bench` 的中位数，超出预算会失败。预算写在 `docs/prd.md` 第 4.9 节，改预算要同步测试 |
| 要重拍 README 截图 | `make screenshots` |

- iOS 只有 app 容器里的文件能移进废纸篓。真正删除账单由 `iOSTests` 验证，界面测试只测到撤销。手动测删除时，资料库要放在 app 的 Documents 下面。
- 改了查找栏或键盘按键栏，软键盘和硬件键盘都要看。跳动只在接硬件键盘时出现。
- 改了顶部或底部的提示条，逐档调系统字号，看 CPU 能不能回到 0。
- 系统的文件选择器不在 app 进程里，界面测试点不到，换资料库只能手动验证。
- 界面测试在 iPhone Duo 外屏上跑不通：导航按钮竖着放在右侧，`navigationBars` 查不到。
- 自测 Mac app 时，用 `make build APP_BUNDLE_PREFIX=<另一个前缀>`，就能和正式版同时运行，偏好和钥匙串也不混。
- 没设 `APP_TEAM_ID` 时，Mac app 用临时签名，只用来确认能编译。
- 没有 CI。第一次克隆后跑 `make hooks`，提交前会自动跑 `make lint`。
