# ScreenMark

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-007AFF.svg)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138.svg)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

原生 macOS 屏幕标注、演示聚光灯与悬浮贴图工具，基于 **Swift 6、AppKit、CoreGraphics、SwiftUI 与 ScreenCaptureKit** 构建，轻量常驻菜单栏（`LSUIElement`），专为屏幕演示、教学录制、代码评审与日常截图标注打造。

> A native macOS screen annotation, cursor spotlight, and pinned screenshot app built with Swift 6, AppKit, CoreGraphics, SwiftUI, and ScreenCaptureKit.

---

## 核心工作流

1. **桌面标注（`⌃A`）**：直接在任意应用窗口之上画箭头、方框、圆圈、荧光笔或输入磨砂底纹文字；使用选择工具 `V`（或按住 `Space`）随时拖拽调整位置，点击选中框右上角半透明 `×` 精准删除。
2. **穿透切换（`Esc`）**：画完按 `Esc` 立即进入**交互穿透模式**操作底层页面（滚动、切标签、点按钮），再按 `Esc` 立刻切回绘制模式继续标注。
3. **框选截图 & 原位悬浮（`X` / `⌘S` / `⌃⇧X`）**：拖拽框选（按住 `Space` 整体平移选区），松手即复制高清 Retina 图到剪贴板，并在屏幕原位弹出悬浮贴图，同时自动收起临时画布。
4. **悬浮贴图操作**：自由拖动摆位、滚轮缩放、悬停底部极细滑块调节透明度、右上角一键复制，支持在贴图上二次标注后再截图；用完双击或按 `Esc` 关闭，手滑误关可按 `⌃⇧R` 一键恢复最近关闭的 5 张贴图。

---

## 主要特性

### 屏幕标注与交互穿透
- **全套绘图工具**：自由画笔（`F`，按住 `Shift` 画直线）、荧光笔（`H`）、直线（`L`）、箭头（`A`）、矩形（`R`）、圆形（`C`，按住 `Option` 半透明填充、`Shift` 锁定 1:1 正方/正圆）、原地磨砂文字输入框（`T`，单击已有文字原地编辑，兼容中文 IME 选词）、笔画橡皮擦（`E`）。
- **精细编辑与选择**：选择工具（`V`）或任意工具下按住 `Space` 拖拽移动线条与文字；相邻线条优先选中后画对象，支持边缘宽松拖拽与方向键微调；选中框右上角半透明磨砂白 `×` 按钮精准删除；`⌘` 点击或框选批量删除。
- **字号与粗细联动**：工具条 `-` / `+` 与 `[` / `]` 同步调节画笔粗细和文字字号，并实时预览正在输入或选中的文字。
- **色彩与自动擦除**：5 个可自定义常用色（`1`–`5`）+ 随机渐变色（`6`）；可开启自动擦除淡出效果，绘制时按住 `Control` 临时反转当前笔画的自动擦除行为。
- **一键穿透 / 绘制切换**：标注状态下按 **`Esc`** 可在**交互穿透模式**与**绘制模式**间自由来回切换（同时支持按住 `Fn` 临时穿透、Caps Lock 或 `⌃⌥I` / 工具条按钮切换）。
- **多显示器隔离与历史管理**：每个屏幕独立画布坐标与渲染，支持撤销/重做（`⌘Z` / `⌘⇧Z`）与清空画布（`⌫`）。

### 截图与原位悬浮贴图
- **全屏截图（`S` / `⌃⇧S`）**：含桌面标注一键复制到剪贴板（可选自动保存 PNG）。
- **区域框选截图（`X` / `⌘S` / `⌃⇧X`）**：高清 Retina 裁剪、复制剪贴板并在原位置无缝弹出原生无边框阴影悬浮贴图。
- **悬浮贴图交互**：拖拽移动、滚轮缩放、悬停底部极细不透明度滑块实时调透明度、右键菜单保存 PNG/还原 100%、双击或 `Esc` 关闭、`⌃⇧R` 恢复最近关闭的贴图。

### 演示辅助工具
- **光标高亮（`⌃S`）**：支持圆形、超椭圆、菱形光环，常亮 / 移动时显示 / 点击时触发三种模式，自带点击波纹扩散动画，支持 `⌃-` / `⌃=` 实时缩放。
- **聚光灯（`⌃L`）**：全屏压暗背景并羽化高亮光标周围区域（圆形/超椭圆/矩形），支持实时缩放。
- **屏幕放大镜（`⌃Z`）**：基于 `ScreenCaptureKit` 实时采集并自动排除 ScreenMark 自身覆盖窗口（避免无限套娃），可自定义倍率、形状与尺寸。
- **独立白板（`W` / `⌃⌥W`）**：纯白、黑板、暖纸或自定义底色，支持无网格 / 点阵 / 方格背景，与桌面标注独立存储。

### 悬浮工具条与设置
- 顶部悬浮控制条（可拖拽、支持 2 秒延迟气泡提示），也提供无工具条的纯净标注模式（`⌃⌥A`）。
- 按 `/` 随时唤出中文使用指南与快捷键速查面板。
- 5 标签页中文偏好设置（通用与权限、标注、光标与聚光灯、白板、快捷键自定义与冲突检测），内置 `ScreenCaptureKit` 实时权限探测与一键清理旧签名 TCC 权限缓存。

---

## 快捷键速查

### 全局快捷键（可在偏好设置中自定义）

| 功能 | 默认快捷键 |
| --- | --- |
| 开始 / 结束屏幕标注 | `⌃A` |
| 纯净标注（隐藏悬浮工具条） | `⌃⌥A` |
| 切换交互穿透模式 | `⌃⌥I`（标注中可直接按 `Esc` 切换） |
| 切换白板画布 | `⌃⌥W` |
| 光标高亮 / 聚光灯 / 屏幕放大镜 | `⌃S` / `⌃L` / `⌃Z` |
| 缩小 / 放大光标与镜头尺寸 | `⌃-` / `⌃=` |
| 全屏截图 / 框选悬浮截图 | `⌃⇧S` / `⌃⇧X` |
| 恢复最近关闭的悬浮截图 | `⌃⇧R` |

### 标注模式内快捷键

| 快捷键 | 说明 |
| --- | --- |
| `Esc` | 在**交互穿透模式**与**绘制模式**间一键切换（速查面板打开时优先关闭面板） |
| `按住 Fn` | 临时交互穿透操作底层窗口 |
| `V` / `按住 Space` | 选择并拖拽移动任意线条或文字（方向键微调） |
| `F` / `H` / `L` / `A` | 自由画笔 / 荧光笔 / 直线 / 箭头 |
| `R` / `C` / `T` / `E` | 矩形 / 圆形 / 文字 / 橡皮擦 |
| `1` – `5` / `6` | 常用色 1–5 / 随机渐变色 |
| `[` / `]` | 减小 / 增大线条粗细与文字字号 |
| `S` / `X`（或 `⌘S`） | 全屏复制截图 / 框选原位悬浮并复制 |
| `W` / `/` | 切换白板 / 打开使用指南与快捷键速查 |
| `⌘Z` / `⌘⇧Z` / `⌫` | 撤销 / 重做 / 删除选中项或清空画布 |

---

## 安装与运行

### 方式一：直接下载预编译压缩包（推荐）

前往本仓库的 [**Releases**](https://github.com/ricardo0wu/ScreenMark/releases) 页面下载最新的 `ScreenMark-v1.0.0-macOS-arm64.zip`：

1. 解压后将 `ScreenMark.app` 拖入 `/Applications`（应用程序）文件夹。
2. 由于安装包采用本地 Ad-hoc 签名（无 Apple Developer ID 公证），首次打开若提示「无法验证开发者」或「已损坏」，请在终端执行一次以下命令解除隔离属性后即可正常打开：
   ```bash
   xattr -cr /Applications/ScreenMark.app
   open /Applications/ScreenMark.app
   ```

### 方式二：从源码编译打包

环境要求：**macOS 14.0+**、**Swift 6.0+**（Xcode 16+ 或 Swift Toolchain）。

```bash
# 克隆仓库
git clone https://github.com/ricardo0wu/ScreenMark.git
cd ScreenMark

# 运行单元测试与离屏渲染测试
swift test

# 编译 Release 版本并打包为 ScreenMark.app
chmod +x scripts/package-app.sh
./scripts/package-app.sh

# 启动应用
open build/ScreenMark.app
```

---

## 系统权限说明

- **录屏与系统录音（Screen Recording）**：用于**全屏/框选截图**以及**屏幕放大镜**的实时画面采集。
- **辅助功能（Accessibility，可选）**：用于在其他应用窗口处于前台时检测鼠标点击波纹以及按住 `Fn` / `Caps Lock` 临时穿透。
- 如果重新编译覆盖应用后录屏权限出现缓存失效，可在菜单栏打开 **设置 → 通用** 点击内置的重置权限并重启按钮。

---

## 项目结构

```text
ScreenMark/
├── Package.swift                 # Swift Package 清单（macOS 14+ / Swift 6）
├── Sources/
│   ├── ScreenMarkCore/           # 无 AppKit 依赖的核心引擎（可独立单元测试）
│   │   ├── Geometry/             # 图形几何计算、吸附与命中测试
│   │   ├── Models/               # 标注数据模型、颜色、快捷键与设置
│   │   ├── Rendering/            # CoreGraphics 离屏与实时渲染器
│   │   └── State/                # 文档撤销栈与演示模式状态机
│   └── ScreenMarkApp/            # macOS 原生应用层
│       ├── App/                  # AppDelegate、AppController 与菜单栏
│       ├── Overlays/             # 多屏画布、悬浮工具条、贴图、框选与速查面板
│       ├── Preferences/          # 5 标签 SwiftUI 偏好设置界面
│       └── Services/             # Carbon 全局热键、截图、放大镜、鼠标与权限服务
├── Tests/ScreenMarkCoreTests/    # 核心几何、状态与离屏渲染单元测试
└── scripts/
    ├── generate-icon.swift       # 程序化生成应用图标
    └── package-app.sh            # 一键构建、签名与打包 ScreenMark.app
```

---

## 开源许可

本项目采用 [MIT License](LICENSE) 开源许可协议。
