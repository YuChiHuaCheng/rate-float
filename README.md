<p align="center">
  <img src="assets/app-icon.png" alt="RateFloat App Icon" width="128" />
</p>

<h1 align="center">RateFloat · 汇率浮窗</h1>

<p align="center">
  <strong>零账号、零依赖的 macOS 原生 Swift 多币种汇率浮窗与桌面小组件</strong><br/>
  9 种常用外币实时盯盘 · 浮窗内置双向换算 · 原生 K 线走势图 · 分币种一次性目标提醒 · WidgetKit 桌面小组件
</p>

<p align="center">
  <img alt="Platform: macOS 14+ Apple Silicon" src="https://img.shields.io/badge/macOS-14%2B%20Apple%20Silicon-111827.svg" />
  <img alt="Swift Native" src="https://img.shields.io/badge/Swift-100%25%20Native-F05138.svg" />
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-34D399.svg" />
  <a href="https://github.com/YuChiHuaCheng/rate-float/releases/latest"><img alt="Download Release" src="https://img.shields.io/badge/Download-v1.6.0-0EA5E9.svg" /></a>
</p>

---

## 核心特性

- **9 种常用基础币种一键切换与手动置顶**：单次批量请求实时同步 **美元 USD、港元 HKD、欧元 EUR、英镑 GBP、日元 JPY（百）、澳元 AUD、加元 CAD、新加坡元 SGD、韩元 KRW（百）** 全部 9 种行情；支持点击每行左侧图钉手动置顶常用币种，点击任意币种行零延迟切换主浮窗。
- **双标签展开抽屉与三卡片概览**：紧凑态内置「目标提醒 / 行情走势 / 关注币种」三联概览卡片与置顶币种速切列表；展开抽屉支持在「汇率走势」与「全部币种（9）」之间一键切换。
- **浮窗内置双向汇率换算（完整快捷键支持）**：左侧输入外币即算人民币，右侧输入人民币反向算外币，内置「粘贴 / 复制结果」快捷按钮与完整 `⌘C / ⌘V / ⌘X / ⌘A / ⌘Z` 编辑菜单支持，实时行情刷新自动重算。
- **原生多周期 K 线走势图**：支持「当日（5 分钟 K 线）/ 近 3 日 / 一个月（日收盘价）」带渐变填充的原生 `Charts` 折线图、区间高低点统计与悬停精确读数；只连接真实交易记录，不伪造休市填补。
- **分币种独立的一次性目标提醒**：按币种独立设置「涨到或高于 / 跌到或低于」目标汇率（最多 4 位小数）；暗色独立设置面板支持点击窗外自动收起并保留草稿；达标后浮窗与桌面小组件变金色高亮并发送一次性系统通知，重启不重复骚扰。
- **原生 macOS WidgetKit 桌面小组件**：
  - **实时汇率（小号）**：跟随浮窗当前关注币种，紧凑展示实时牌价、涨跌幅/涨跌额、行情时间与达标金色状态。
  - **汇率变动走势（中号 / 大号）**：原生 `Charts` 折线图与渐变填充展示区间走势、最高/最低点与涨跌幅度（中号近 3 日，大号同时展示近 3 日 + 近 1 月双图）。
  - 小组件每 15 分钟在后台独立刷新（主程序关闭也可自动更新），点击桌面小组件直接唤起主浮窗。
- **零依赖原生体验**：纯 Swift / AppKit / SwiftUI / Charts / WidgetKit 构建，无需账号、API Key 或 Electron 运行时，菜单栏常驻、支持窗口置顶与位置记忆。

---

## 下载与使用

前往 [GitHub Releases](https://github.com/YuChiHuaCheng/rate-float/releases) 下载 `RateFloat-v1.6.0-macOS-arm64.zip` 解压得到 **`汇率浮窗.app`**，建议拖入「应用程序（`/Applications`）」后双击打开。

> **签名提示**：本应用采用本地临时签名（Ad-hoc），未经 Apple 开发者公证。首次打开若提示无法验证开发者，请在「系统设置 → 隐私与安全性」中点击「仍要打开」，或执行 `xattr -dr com.apple.quarantine /Applications/汇率浮窗.app`。

### 添加 macOS 桌面小组件

1. 先运行一次 `汇率浮窗.app`（让系统注册小组件扩展并写入初始快照）。
2. 在 macOS 桌面空白处右键 → **「编辑小组件」**（或通知中心底部「编辑小组件」），搜索 **「汇率浮窗」**，将 **「实时汇率」** 或 **「汇率变动走势」** 拖到桌面即可。

### 浮窗常用操作

- **切换币种**：点击左上角 `USD → CNY ▾` 按钮，或在菜单栏 / `…` 菜单选择「切换币种」。
- **拖动窗口**：按住顶部币种按钮与右侧图标之间的区域（手形图标处）拖动，退出再开自动恢复位置。
- **双向换算**：在「双向换算」左右输入框直接输入金额，点击「复制结果」一键拷贝。
- **目标提醒**：点击目标卡片或菜单「设置目标汇率…」，设定阈值并启用一次提醒；达标后变金色，如需再次提醒可手动重新启用或移除。
- **展开走势图**：点击底部「展开走势图 / 汇率走势」切换面板高度。

---

## 数据口径与边界说明

- **统一同源数据**：数据源为新浪财经对应币种 `fx_s*cny` 实时与历史接口，每次解析严格校验品种标识与中文名称，不混用离岸人民币 CNH、每日中间价或跨币种数据，且绝不在主源失败时静默切换其他来源。
- **日期与时间口径**：统一使用北京时间（`Asia/Shanghai`）。报价超过 15 分钟标注「报价较旧」，周末标注「周末 · 最近报价」；断网保留同源上次报价，不编造默认数值。
- **提醒触发边界**：仅在应用运行、联网、处于当前币种且报价未超过 15 分钟时检测达标；先将达标记录写入 `UserDefaults` 再发系统通知，确保每个目标严格只提醒一次。

---

## 从源码构建与测试

需 Apple Silicon Mac、macOS 14+ 及 Xcode Command Line Tools（无需安装完整 Xcode）：

```bash
# 构建主程序、生成图标、打包 WidgetKit 扩展并自动注册到系统
zsh build.sh

# 运行全量 6 套离线单元测试
zsh test.sh

# 运行全量单元测试 + 真实新浪 HTTPS 实时/历史接口联调
zsh test.sh --live
```

### 源码结构

```text
rate-float/
├── assets/
│   ├── AppIcon.icns                     # macOS 多分辨率原生应用图标
│   └── app-icon.png                     # 1024px 图标预览
├── scripts/
│   └── generate_icon.swift              # CoreGraphics 图标生成脚本
├── Sources/
│   ├── RateTheme.swift                  # 统一暗色视觉 Token（画布/卡片/边框/语义色）
│   ├── Quote.swift                      # 9 种基础币种定义、新浪实时/批量取数与强校验
│   ├── Converter.swift                  # 双向金额解析、正反向精确换算与复制状态
│   ├── History.swift                    # 新浪 5m/日 K 线解析、北京时间过滤与 TrendStats
│   ├── HistoryView.swift                # SwiftUI Charts 多周期走势图与悬停读数
│   ├── TargetAlert.swift                # 分币种一次性目标状态机与持久化去重
│   ├── TargetReminder.swift             # macOS 系统通知权限与目标设置面板
│   ├── WindowInteraction.swift          # AppKit 原生顶部拖动热区与边框宿主
│   ├── WidgetShared.swift               # 主程序与沙盒小组件共享状态快照
│   ├── App.swift                        # 浮窗主视图、菜单栏、多币种防串台调度
│   └── WidgetExtension/
│       └── CurrencyWidgetExtension.swift # WidgetKit 桌面小组件（实时汇率 + 变动走势图）
├── Tests/                               # 6 套 Swift 自动化回归测试套件
├── build.sh                             # 一键编译、打包、签名与 PlugInKit 注册脚本
└── test.sh                              # 离线单测与 --live 实网测试入口
```

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
