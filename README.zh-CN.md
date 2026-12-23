# LoomGlass

[English](README.md) · 简体中文 · [MITNC-1.0](LICENSE)

LoomGlass 是为 [Telegram Loom](https://github.com/TelegramMessenger/Loom) 开发的 macOS 组件库，基于 [bilalgursen/liquid-glass](https://github.com/bilalgursen/liquid-glass) 的 React 实现移植了 [22 个玻璃组件](#组件索引)。用 Loom 声明界面，用 Swift 处理业务事件，AppKit 负责原生输入，Metal 渲染玻璃效果。

仓库还提供一个原生 macOS 演示应用。它的布局、导航和交互示例参考了 [Liquid Glass UI 官网](https://liquidglass.onemorethink.dev/)及其[组件文档](https://liquidglass.onemorethink.dev/docs)。应用在本地运行，无需浏览器或 WebView。

## 快速开始

需要 macOS 14 或更新版本，以及 Swift 5.9 或更新版本。完整玻璃效果还需要可用的 Metal 设备。在包含 [Package.swift](Package.swift) 的仓库根目录运行以下命令。

```sh
swift run LoomGlassDemo
```

| 目标 | 入口 |
| --- | --- |
| 浏览演示 | 从首页或 **Components** 菜单进入组件页。按 ⌘T 切换主题，⌘E 打开检查器，⌘0 返回首页 |
| 试用单个组件 | 从 **LoomGlass Examples** 打开独立窗口。组件页的 **Code** 标签使用相同的 [Loom 示例源码](Demo/Gallery/Resources/Examples/) |
| 接入已有应用 | [添加本地依赖](#接入已有应用)，只链接 `LoomGlass` 产品，在 Loom 文件里写 `import "glass:ui"` |
| 加载动态页面 | 编译前根据源码来源[选择信任等级](#选择页面信任等级) |
| 试用订单流程 | 运行 `swift run --package-path Examples/Orders Orders`，在[订单示例](Examples/Orders/README.md)里模拟失败、重试和撤销。示例只使用本地数据 |

## 上游基线

组件实现锁定在 [Liquid Glass UI v3.4.28 的源码](https://github.com/bilalgursen/liquid-glass/tree/3b8629b422298e55943fdde44501746527aba93b/src/components/liquid-glass)，对应提交 [`3b8629b422298e55943fdde44501746527aba93b`](https://github.com/bilalgursen/liquid-glass/commit/3b8629b422298e55943fdde44501746527aba93b)。[UPSTREAM_COMMIT](UPSTREAM_COMMIT) 保存完整提交号，动效对照脚本用它核验参考源码。LoomGlass 演示应用独立发布，当前版本为 `0.0.1`。SwiftPM 只使用随仓库提供的 Loom，无需安装上游 React 项目。

[查看该提交之后的上游变化](https://github.com/bilalgursen/liquid-glass/compare/3b8629b422298e55943fdde44501746527aba93b...main) · [如何跟踪和更新基线](AGENTS.md#tracking-upstream-changes) · [复现动效对照](Demo/README.md#reproduce-the-paired-recordings)

## 接入已有应用

将本仓库或解压后的源码目录放在应用项目旁，示例假定目录名为 `LoomGlass`。如果目录名不同，请调整下面的相对路径。保留随附的 `Vendor/Loom`，其中包含命名模块、组件绑定、编辑器补全和原生动画所用的 Loom 扩展。若工作区已经引入另一份 Loom，请先统一成同一份依赖。此版本按本地路径分发。

以下是最小的 `Client/Package.swift`。已有项目只需将依赖、产品和资源声明合并到自己的清单中。

```swift
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Client",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "LoomGlass", path: "../LoomGlass")],
    targets: [
        .executableTarget(
            name: "Client",
            dependencies: [.product(name: "LoomGlass", package: "LoomGlass")],
            resources: [.copy("Preferences.loom")]
        )
    ]
)
```

### 在 Loom 里声明界面

将代码保存为 `Sources/Client/Preferences.loom`。这个页面用开关编辑偏好，保存按钮由业务回调切换状态。成功时波纹从按钮位置展开。修改开关后可再次保存。

```loom
import "glass:ui"

state reminder = false
state phase = "idle"
state revision = 0

on saved() {
    phase = "success"
    revision += 1
}

GlassSweep(id: "feedback", trigger: revision, anchor: "save") {
    VStack(spacing: 28) {
        GlassSwitch(id: "reminder", isOn: $reminder, label: "Due date reminders",
            disabled: phase == "pending").onChange { phase = "idle" }
        GlassActionButton(id: "save", label: "Save", phase: phase,
            pending: "Saving", success: "Saved").onTap {
                phase = "pending"
                emit("savePreference", reminder)
            }
    }
}
```

### 在 AppKit 里挂载

从已有窗口的控制器创建 `Preferences`，在窗口存续期间强引用它。`GlassScreen` 管理视图、事件和系统外观监听。下面的 `UserDefaults` 只保存本地偏好。异步服务可以参照订单示例，在收到结果后回到主线程调用 `send`。

```swift
import AppKit
import LoomGlass

@MainActor
final class Preferences {
    let screen: GlassScreen

    init(window: NSWindow) throws {
        guard let file = Bundle.module.url(forResource: "Preferences", withExtension: "loom") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        screen = try GlassScreen(
            contentsOf: file,
            frame: window.contentLayoutRect,
            initialState: ["reminder": .bool(UserDefaults.standard.bool(forKey: "reminder"))]
        )
        screen.onEvent = { [weak screen] event, values in
            guard event == "savePreference", let enabled = values.first else { return }
            UserDefaults.standard.set(enabled.isTruthy, forKey: "reminder")
            DispatchQueue.main.async { [weak screen] in screen?.send("saved") }
        }
        window.contentView = screen.view
    }
}
```

如果从空项目开始，参考[独立入口](Examples/Orders/Sources/Orders/main.swift)中的 `NSApplicationDelegate`、资源加载和窗口生命周期。使用 Xcode 的 App target 时，按自己的资源位置选择 `Bundle.main` 或 `Bundle.module`。手工组装 `.app` 时按[打包脚本](scripts/package-macos.sh)把 SwiftPM 资源包复制到 `Contents/Resources`，包括 `LoomGlass_LoomGlass.bundle`、`Loom_LoomCompiler.bundle`、`Loom_LoomUI.bundle` 和业务资源包。

## 选择页面信任等级

由宿主在编译前指定 `trust`。`GlassTrust` 是 Loom 的 `LoomTrust` 别名，只需 `import LoomGlass`。为兼容已有应用，省略 `trust` 时仍按 `.app` 处理。**加载外部源码时请显式选择低权限等级**。

| 等级 | 适用来源 | 可调用的宿主函数 |
| --- | --- | --- |
| `.app` | 应用内置的可信源码 | 包括应用专用函数和自定义 Metal 效果 |
| `.user` | 宿主允许用户编辑的页面 | `.public` 和 `.user`，排除标为敏感的函数 |
| `.untrusted` | 其他外部提供的页面 | 仅 `.public`，排除标为敏感的函数 |

直接加载可用 `try GlassScreen(source: source, trust: .user)` 或 `try GlassScreen(contentsOf: file, trust: .untrusted)`。要把动态页面嵌入可信页面，可以单独编译子页面并保留返回的 `GlassScreen`。

```swift
@MainActor
func mountUserPage(_ source: String, in parent: GlassScreen, frame: NSRect) throws -> GlassScreen {
    let document = try GlassDocument(source: source, trust: .user)
    let child = try GlassScreen(document: document, frame: frame)
    parent.view.addSubview(child.view)
    return child
}
```

- `GlassScreen(document:)` 沿用文档的信任等级。父子页面各自管理状态、控件 ID 和 `onEvent`。宿主要逐个校验动态页面发出的事件名、参数类型和业务权限。不要把任意事件直接转发给父页面。
- `GlassDocument(contentsOf:trust:)` 以入口文件的目录为相对导入根。内联源码需要相对导入时，使用 `GlassDocument(source:trust:directory:)` 并传入专用目录。导入的模块接受同一等级的检查。编译失败会抛错，不会自动提升权限。
- 三个等级都能使用 `import "glass:ui"`，22 个组件的参数、默认值和绑定写法相同。低权限版本使用 [Loom 内置材质与控件](Sources/LoomGlass/Resources/Restricted/glass_ui.loom)和原生输入框，保留业务交互。`GlassSweep` 只显示插槽内容，`GlassBadge` 的文字保持静止，弹层按可用空间定位。自定义折射、弹簧形变、`lg`、`glassUI` 和 `glass:layer` 仅供 `.app` 使用。
- 为编辑器或自定义宿主调用 `GlassLibrary.completionData(directory:trust:)`、`makeLibraries(trust:)`、`loadPreludeSource(trust:)` 或 `makeContext(dark:trust:)` 时，传入与页面相同的等级。保留 `__glass` 前缀给组件运行时。

## 状态和事件

- 每个控件需要一个当前页面内唯一、非空、稳定的字符串 `id`。列表用主键拼接 `id`，例如 `"paid-"+order.number`。同一个 `GlassDocument` 可创建多个相互独立的 `GlassScreen`。
- 可写状态用 `$name`。例如 `GlassSwitch(id: "notify", isOn: $notify)` 在触发 `.onChange` 前已写回 `notify`。列表项或计算值可以直接传表达式，业务在 `.onChange { rows[i] = newValue }` 中接管写入。
- 自定义 `.onTap` 或 `.onChange` 会替换该控件的默认回调。需要同时通知 Swift 时，在回调里显式 `emit`。Loom 的同名 `on event(...)` 优先处理事件，其余事件通过 `screen.onEvent` 送到 Swift。
- `try screen.set("phase", "pending")` 或 `try screen.set(["phase": "success", "revision": 2])` 写入页面状态。批量写入会先检查所有状态名。`screen.value("phase")` 读取值。`screen.send("saved")` 调用 Loom 的 `on saved()`，找不到处理器时返回 `false`。
- `GlassScreen` 的 `appearance` 可取 `.system`、`.light` 或 `.dark`。`reduceMotion` 默认跟随系统，也可以设为 `true` 或 `false`。`try screen.validateIDs()` 可检查动态列表更新后的重复或空 ID。
- `import g from "glass:ui"` 可通过 `g.GlassButton(...)` 避免业务名称冲突。编译诊断见 `document.warnings`。

| 默认事件 | 参数 | 触发条件 |
| --- | --- | --- |
| `glassPressed` | `id` | 普通按钮、空闲的操作按钮或可点击卡片 |
| `glassChanged` | `id, newValue` | 值、选择或绑定的显示状态变化 |
| `glassSubmitted` | `id, text` | 在输入框或搜索框按回车 |
| `glassConfirmed` / `glassCancelled` | `id` | 对话框确认、取消、Esc 或允许的背景关闭 |
| `glassToastAction` | `id` | 触发通知的操作按钮 |

`GlassInput` 和 `GlassSearch` 在输入法组字时隐藏占位文字。选词上屏后才更新文本绑定并触发 `.onChange`。取消组字后，空输入框会重新显示占位文字。

## 组件索引

以下每个链接都指向可单独加载的 `.loom` 文件。完整参数和默认值见 [glass:ui](Sources/LoomGlass/Resources/Modules/glass_ui.loom)，也可以在 Demo 的 **Code** 和 **API** 区域查看。动效说明以 `.app` 为准。索引从 0 开始。宽高单位为点，时间单位为秒。

| 组件示例 | 业务参数及行为 |
| --- | --- |
| [GlassButton](Demo/Gallery/Resources/Examples/button.loom) | `label`、`symbol`、`color`、`size`，支持按压、拖出和回弹 |
| [GlassActionButton](Demo/Gallery/Resources/Examples/action-button.loom) | 业务控制 `phase`，可选 `"idle"`、`"pending"`、`"success"`。失败时改回空闲并更新文案 |
| [GlassTabs](Demo/Gallery/Resources/Examples/tabs.loom) | `items`、`selection`、`symbols`，支持点击和拖动切换，最多 32 项 |
| [GlassBadge](Demo/Gallery/Resources/Examples/badge.loom) | `label`、`color`、`tint`、`moving`，可循环移动文字 |
| [GlassSlideToConfirm](Demo/Gallery/Resources/Examples/slide-to-confirm.loom) | 绑定 `confirmed`。拖到行程的 90% 或以上松手、按空格或回车，或执行与标签同名的辅助功能操作即可确认 |
| [GlassCard](Demo/Gallery/Resources/Examples/card.loom) | `width`、`height`、`radius`、内容插槽。含独立子控件时保留默认 `interactive: false` |
| [GlassSlider](Demo/Gallery/Resources/Examples/slider.loom) | 从 `minimum` 开始按十进制步长调整 `value`。步长不能整除区间时仍可到达 `maximum`。设为 `step: 0` 可连续调整 |
| [GlassSwitch](Demo/Gallery/Resources/Examples/switch.loom) | `isOn`、`label`、`description`，支持点击和拖动。禁用时取消当前拖动 |
| [GlassCheckbox](Demo/Gallery/Resources/Examples/checkbox.loom) | `checked`、`label`、`circle` |
| [GlassSelect](Demo/Gallery/Resources/Examples/select.loom) | `items`、`selection`。`-1` 显示占位符，支持向上展开和键盘选择 |
| [GlassButtonGroup](Demo/Gallery/Resources/Examples/button-group.loom) | `items`、`selection`、`symbols`。默认 `-1` 表示未选，最多 32 项 |
| [GlassDropdownMenu](Demo/Gallery/Resources/Examples/dropdown-menu.loom) | `label`、`items`、`symbols`。`.onChange` 获取操作索引 |
| [GlassPopover](Demo/Gallery/Resources/Examples/popover.loom) | 传 `presented: $open` 可由页面控制显隐。Tab 和 Shift-Tab 遍历内容插槽里的控件，Escape 让焦点回到触发按钮 |
| [GlassMenu](Demo/Gallery/Resources/Examples/menu.loom) | `symbol`、`items`。`destructive` 指定需要高亮警示的索引 |
| [GlassSearch](Demo/Gallery/Resources/Examples/search.loom) | `text`、`placeholder`。页面负责筛选数据 |
| [GlassInput](Demo/Gallery/Resources/Examples/input.loom) | `text`、`symbol`、`clearable`，使用原生编辑器，支持中文输入 |
| [GlassDialog](Demo/Gallery/Resources/Examples/dialog.loom) | `presented`、`title`、`message`、`confirm`、`cancel`。放在页面根 `ZStack` 的上层 |
| [GlassAccordion](Demo/Gallery/Resources/Examples/accordion.loom) | `expanded`、`title`、`height`。高度指定展开后的内容区域 |
| [GlassToast](Demo/Gallery/Resources/Examples/toast.loom) | `presented`、`message`、`action`。默认 3 秒，`duration: 0` 取消自动关闭 |
| [GlassDateReel](Demo/Gallery/Resources/Examples/date-reel.loom) | `date` 为 `[年,月,日]`。`showsTime: true` 时追加小时、分钟，按公历校正月底 |
| [GlassCarousel](Demo/Gallery/Resources/Examples/carousel.loom) | `items`、`selection`、`vertical`、`slot slide(item,i)`，最多 100 页 |
| [GlassSweep](Demo/Gallery/Resources/Examples/sweep.loom) | 包住要波动的内容。改变 `trigger` 播放一次，`anchor` 指向按钮 ID，也可传 `direction` 选择起始边 |

选择器和菜单最多读取 100 项，超过 6 行可滚动。`GlassSelect` 和 `GlassMenu` 默认在触发器下方展开，空间不足时可向上翻转。`GlassDropdownMenu` 和 `GlassPopover` 默认从触发器原位展开，边缘处会向窗口内侧平移。四者的 `placement` 都可显式设为 `"top"` 或 `"bottom"`。避免父级 `.clip()` 截断弹层。`GlassButton` 和 `GlassCard` 可通过 `slot backdrop` 提供折射背景。

使用 `GlassSlideToConfirm` 时，方向键和辅助功能的递增、递减操作每次调整 10 个百分点，Page Up 和 Page Down 每次调整 25 个百分点，Home 和 End 可预览两端位置。即使预览到 100%，`confirmed` 也保持不变。禁用会取消当前预览或拖动，即使松手前重新启用，原手势也不会提交。

## 应用级动画与手势的分工

页面只需 `import "glass:ui"`。组件运行时负责注册控件、调度动画和管理图层。[Demo/App](Demo/App/main.swift) 负责应用入口、窗口和菜单，[Demo/Gallery](Demo/Gallery/) 负责文档、示例和页面动效。要单独调试公开组件，可打开 **LoomGlass Examples** 的独立窗口，或运行订单项目。

- [Loom 模板](Sources/LoomGlass/Resources/Modules/glass_ui.loom)声明控件结构、内容插槽、键盘与辅助功能语义和初始外观。列表和绑定保留原作用域。显式覆盖的业务手势仍交给 Loom 执行。
- [交互控制器](Sources/LoomGlass/GlassInteraction.swift)按窗口管理活动控件。在 Loom 命中测试、拖动阈值和取消处理之后，内建按压、悬停、拖动和滚动直接送到 Swift。值发生变化时继续走组件原有的绑定和 `.onChange`，例如滑块依旧连续写回。输入法、选区和焦点由原生编辑器管理。
- [Swift 动画](Sources/LoomGlass/GlassPresentation.swift)按显示回调推进活动控件，更新 [按钮与波纹](Sources/LoomGlass/GlassSurfaceMotion.swift)、[组合控件](Sources/LoomGlass/GlassControlMotion.swift) 和 [弹层](Sources/LoomGlass/GlassPopupMotion.swift)。按钮被移动或缩放时，遮罩读取同一帧的 Metal 轮廓。波纹起点保持固定。
- [Loom 原生呈现接口](Vendor/Loom/Sources/LoomUI/NativePresentation.swift)同步元素样式、Core Animation 图层和 Metal 参数。位移、透明度和材质参数可以直接提交。尺寸、文本、遮罩等需要重新布局或绘制时，走合并后的渲染流程。首次挂载、结构切换和真实业务数据变化仍会触发 Loom 工作。
- 空闲控件不订阅独立定时器。系统开启减少动态效果时，拖动继续跟随指针，状态直接落到目标值。`GlassScreen.reduceMotion` 可覆盖系统设置，设为 `nil` 后恢复跟随。

## 页面加载与状态更新

- 每个等级都可以复用同一个 `GlassDocument` 创建多个窗口。只有 `.app` 会复用进程内的已编译文档缓存。缓存按 UTF-8 字节匹配，每次重新解析相对导入路径并核对模块内容。传入自定义库或使用 SVG 的页面会重新编译。各窗口仍有独立的运行状态。
- `GlassScreen.set` 会先验证状态名。相同值在没有待处理更新时直接返回。单个控件的数据变化只更新有关的绑定和效果，增删、重排控件或切换主题时重新核对整棵树。固定轨道内的滑块可直接更新填充矩形。
- 打包脚本会在签名前把图库编译成 `LoomGlassGallery.loomb`。安装包的 `--check` 重新编译源码并验证字节码内容。源码运行和编辑器继续读取 Loom 文件。

### 对比改动前后的性能

用同一份[测试驱动](scripts/benchmark-updates.swift)比较两个源码目录。在当前仓库执行下列命令，把 `/path/to/original/LoomGlass` 换成改动前的目录。两个输出目录应为空。

```sh
./scripts/benchmark-glass.sh /tmp/glass-before /path/to/original/LoomGlass 7 --updates
./scripts/benchmark-glass.sh /tmp/glass-after . 7 --updates
python3 scripts/compare-updates.py /tmp/glass-before /tmp/glass-after
```

每轮先预热，再记录 8 次文档加载或 64 次状态更新。`documentRepeat` 重复加载相同源码，`documentChanged` 每次更换初始文本。两者都不含挂载。状态测试在相同尺寸的离屏窗口里放置滑块、开关、文本、矩形和 0、36、144 或 360 个预先挂载的空闲按钮。`slider` 只计同步写入，`sliderFrame` 还包括推进一次 120 Hz 动画、提交并刷新 Core Animation 事务。耗时以微秒计，未等待 GPU 和显示器。比较脚本按操作、按钮数、轮次和样本序号核对数据，输出中位数、P95 和平均值。两次运行的 `frames.csv` 另含下方 30 个动画场景。

## 开发与打包

```sh
swift run LoomGlassDemo --check
swift run LoomGlassDemo --test
swift test
swift run --package-path Examples/Orders Orders --check
./scripts/package-macos.sh demo
./scripts/package-macos.sh orders
python3 scripts/package-library.py
python3 scripts/check-library.py
```

- `dist/LoomGlass.zip` 是可解压的 SwiftPM 源码包，包含双语文档、协作指南、上游提交号、库、Demo、订单示例、测试、脚本和本地 Loom 依赖，排除构建缓存、录像与应用二进制。
- [独立接入检查](scripts/check-library.py)把 ZIP 解压到新的临时目录，核对中英文 README 的示例代码是否一致，再将接入代码原样组成一个新项目，验证三个等级和嵌套页面，再运行订单项目，检查产物中没有混入 Demo 和检查器。
- `dist/LoomGlass.app.zip` 和 `dist/LoomGlass Orders.zip` 是当前 Mac 架构的演示应用。本地 ad hoc 签名，未做 Apple 公证。脚本在替换旧产物之前会解压、验证签名、核对资源并执行应用自检。
- [库测试](Tests/LoomGlassTests/)覆盖独立窗口、模块解析、绑定、原生输入、点击和拖动、弹层反向、日期边界、轮播、波纹以及订单流程。[Demo 测试](Tests/LoomLiquidGlassTests/)覆盖样例、原页面行为和参考尺寸。
- [共享实现](Sources/LoomGlass/)只依赖 LoomCore、LoomCompiler 和 LoomUI。演示导航、页面级示范动画、检查器和专用场景在 [Demo/Gallery](Demo/Gallery/) 中。演示里的商品、预设时间、自动重试和多步骤编排由调用页面管理。

## 复现历史版本的性能对比

这里的 1.1.0 和 1.2.0 是 LoomGlass 组件库的历史测试版本。1.2.0 保留了 1.1.0 的 22 个公开组件、参数顺序、默认值和业务回调。上游 React 版本和演示应用各自独立编号。

在有 Metal 的 Mac 图形会话中，通过[同一套测试驱动](scripts/benchmark-glass.swift)对比 1.1.0 和当前源码。下例中的 `Before.zip` 是随验收报告保存的 1.1.0 源码包，也可传已解压的旧包目录。结果目录需为空。Python 3 需安装 NumPy 和 Pillow，录屏还需 macOS 15 或更新版本、录屏权限、FFmpeg 和 ffprobe。

```sh
./scripts/verify-hybrid.sh "/path/to/Before.zip" "/tmp/glass-run" --live --record
open "/tmp/glass-run/report/index.html"
```

- 默认先预热，再对每个场景运行 7 轮 Release 测试。多屏环境可设置 `GLASS_HZ=60` 或 `GLASS_HZ=120` 固定一个屏幕。两种屏幕均连接时，用 `--both` 替代 `--live` 可分别采集两组回调。省略 `--live` 和 `--record` 仍能复验固定时钟下的耗时、像素与着色器参数。
- 固定步长下对比 22 个独立控件及 8 个组合与压力场景，浅色和深色按帧输出 2× PNG，网格和减少动态效果取三个采样点。组件每帧耗时计入当帧输入、状态推进、绘制提交和刷新，单独运行的截图不计入耗时。显示回调不代表 GPU 完成时间或最终上屏帧率。
- [对比脚本](scripts/compare-glass.py)核对 4,310 对图像，检查滑动确认对勾的连续性、按钮与波纹遮罩的几何误差和持续加载时的求值次数。[录像检测](scripts/check-glass-sweep.py)还会检查按钮内部缺口、锐边、移动后的下缘与旧阴影。图像基线要求操作系统、字体、显示比例等条件一致。

## 许可证

LoomGlass 的原创代码和文档采用 [MIT + NO CLAUDE 许可证（MITNC-1.0）](LICENSE)，© 2026 foreverzmy。这份[源码可用许可证](https://github.com/the-shop/mitnc)允许在遵守条款的前提下商用、修改和再分发。第 2 条明确排除了 Anthropic, PBC 及该条款规定的其他主体。

### 第三方许可

随包保留 [Loom](Vendor/Loom/LICENSE)、[Liquid Glass UI](Sources/LoomGlass/Resources/Liquid-Glass-UI-LICENSE.txt)、[Hugeicons](Sources/LoomGlass/Resources/Hugeicons-LICENSE.txt)、[Geist 与 Geist Mono](Sources/LoomGlass/Resources/Fonts/Geist-LICENSE.txt) 和 [Cal Sans](Sources/LoomGlass/Resources/Fonts/CalSans-LICENSE.txt) 的许可文件。
