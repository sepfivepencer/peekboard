# Peekboard

**只做 Mac 的极简浏览器：每个工作区是一面实时网页卡片墙。**

把常用网站按工作区分组，一眼看到所有页面的实时状态；点一张卡片放大进入，按 Esc 缩回墙面。每个账号都是独立的登录，同一个网站可以同时登录好几个账号。

*A minimal, Mac-only browser. Each workspace is a wall of live website cards — click to zoom in, Esc to zoom back. Every account has its own isolated login, so one site can be signed in with several accounts at once. Built with SwiftUI and WKWebView.*

macOS 14+ · Swift / SwiftUI · WKWebView（Safari 内核）· MIT 开源 · 原型 v0.2

官网：**[peekboard.hpcde.app](https://peekboard.hpcde.app/)**

## 下载

**[⬇ 下载 Peekboard.dmg](https://github.com/sepfivepencer/peekboard/releases/latest/download/Peekboard.dmg)**（最新版本，约 2.1 MB）· [所有版本](https://github.com/sepfivepencer/peekboard/releases)

- 需要 macOS 14 或更新版本；通用版，Apple Silicon 和 Intel Mac 都能用。
- 打开 DMG，把 Peekboard 拖进"应用程序"文件夹。

**第一次打开：** Peekboard 没有经过 Apple 公证（作者没有付费开发者账号），所以第一次打开会被 macOS 拦下，提示"无法验证开发者"或"已损坏"。任选一种方法放行，只需要做一次：

1. 先双击打开一次 Peekboard，被拦下后点"完成"；然后打开"系统设置 → 隐私与安全性"，滚动到"安全性"一栏，点 Peekboard 旁边的"仍要打开"，输入密码确认。
2. 或者在"终端"里运行：

   ```bash
   xattr -dr com.apple.quarantine /Applications/Peekboard.app
   ```

![卡片墙：同一网站的卡片自动排在一起，侧边栏可以预览每个工作区里的网站](docs/screenshots/wall.jpg)

## 功能

### 实时卡片墙，像 Mission Control 一样放大缩回

- 卡片里是真正在运行的网页，不是静态截图。
- 点卡片平滑放大到全屏，按 Esc 或双指捏合缩回墙面。
- 卡片里的网页按放大后的尺寸排版再整体缩小，所以放大只是缩放，内容不会跳动、不会被裁切。
- 同一网站的卡片自动排在一起，行首显示网站图标；只有一张的归到"其他"，排在后面。

![放大进入网页，工具栏显示网站、账号和标题](docs/screenshots/open.jpg)

### 一个网站，多个账号

- 每个**账号**是一份完全独立的登录存储（Cookie、本地存储、缓存都分开）。
- 选"新账号"添加网站，就能在同一个网站登录另一个账号；多张卡片选同一个账号就共用登录。
- 点侧边栏的账号可以改名、改颜色、查看和删除它的窗口、退出登录或删除账号。

### 休眠与保活，省内存

- 卡片右键"让它休眠"：网页进程被释放，卡片只显示网站图标。
- 离开一个工作区后，它的网页继续在后台运行，**到了保活时间（默认 5 分钟）才自动休眠**；正在播放音视频的不会被休眠。保活时间可在工作区右键里改，侧边栏会显示倒计时。
- 唤醒：点休眠的卡片直接唤醒并进入；右键空白处"一键唤醒所有"；或右上角"选择"几张后批量唤醒。

![休眠的卡片只显示网站图标；侧边栏显示后台工作区的保活倒计时](docs/screenshots/sleep.jpg)

### 实时资源占用

- 资源面板（⌥⌘R）列出每个运行中网页的内存和 CPU，按内存排序，可以直接点 🌙 休眠占用最多的那个。
- 同时显示图形（GPU）、网络和主程序这些共享进程。内存口径与活动监视器的"内存"一列一致。
- 底部仪表盘和资源面板都可以关闭；都关闭时停止采样，不额外占资源。

![资源占用面板：每个网页的内存和 CPU](docs/screenshots/resources.jpg)

### 插件

- 导入标准的浏览器插件（Chrome / Safari 扩展格式）：解压后的文件夹或 .zip。需要 macOS 15.4 或更新版本。
- 安装前列出它能访问的网站和申请的权限，同意后才安装。
- 每个插件可以选择在哪些账号生效；不同账号里的插件互相隔离，只能看到自己账号的网页和 Cookie。
- 放大网页时，插件图标和角标显示在工具栏，点击打开弹窗。
- 实测可用：Dark Reader（深色模式）、uBlock Origin Lite（广告过滤）、TWP（网页翻译）。

### 其他

- 侧边栏点开工作区，预览里面的网站，点一个直接跳过去。
- 工作区图标可以选系统图标，也可以上传本地图片。
- 网站图标（favicon）自动获取并缓存。
- 拖动卡片排序；⌃1–⌃9 切换工作区。

## 从源码编译

不想下载安装包，也可以自己编译。需要 macOS 14 或更新版本、Apple Silicon 或 Intel Mac，以及 Xcode 或 Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/sepfivepencer/peekboard.git
cd peekboard
./scripts/build-app.sh
open build/Peekboard.app
```

- 只装了 Command Line Tools 也能编译：脚本会自动改用 macOS 26.x SDK（macOS 27 SDK 里的 SwiftUI 宏插件只随完整 Xcode 提供）。
- 应用使用 ad-hoc 签名，不需要开发者账号。自己编译的不带"隔离"标记，一般可以直接打开；如果被拦下，按上面"第一次打开"的方法处理。
- 想放进"应用程序"文件夹：`cp -R build/Peekboard.app /Applications/`

## 使用

| 想做的事 | 怎么做 |
|---|---|
| 进入网站 / 回到墙面 | 点卡片 / Esc、双指捏合或工具栏"回到墙面" |
| 添加网站 | 工具栏 ＋，或墙上的"添加网站"卡片；选已有账号就共用登录，选"新账号"就是全新的独立登录 |
| 同一网站再加一个账号 | 卡片右键 →"用另一个账号再添加一份…" |
| 休眠 / 唤醒 | 卡片右键；空白处右键"一键唤醒所有 / 全部休眠"；右上角"选择"后批量操作 |
| 改保活时间 | 侧边栏工作区右键，或卡片墙空白处右键 →"离开后保活时间"：1 / 5 / 15 / 30 / 60 分钟或永不休眠 |
| 新建 / 编辑工作区 | 侧边栏底部"新工作区"，或工作区右键 →"编辑名称和图标…" |
| 管理账号 | 点侧边栏的账号 |
| 导入和管理插件 | 工具栏拼图图标，或"显示 → 插件…" |
| 查看资源占用 | 工具栏仪表图标，或"显示 → 资源占用面板" |
| 进入工作区时自动加载几个网页 | 底部仪表盘的"进入工作区自动加载"，其余的点开才加载 |

### 快捷键

| 快捷键 | 作用 |
|---|---|
| Esc / 双指捏合 | 回到墙面（网页视频全屏时 Esc 交给网页） |
| ⌃1 – ⌃9 | 切换到第 1–9 个工作区 |
| ⌥⌘R | 显示 / 隐藏资源占用面板 |
| ⌥⌘D | 显示 / 隐藏底部仪表盘 |
| ⌥⌘E | 导入和管理插件 |

## 隐私

- 没有账号系统，没有统计或遥测，所有数据都在本机。
- 网站图标只向网站本身请求，不经过任何第三方图标服务。
- 数据位置：
  - 工作区、账号、截图、图标：`~/Library/Application Support/Peekboard/`
  - 每个账号的登录数据：`~/Library/WebKit/io.github.peekboard/WebsiteDataStore/<账号ID>/`
  - 插件：`~/Library/Application Support/Peekboard/Extensions/`
- 插件能读取和修改它生效的网页，请只安装信任的插件。
- 在账号管理里"退出登录"或"删除账号"，会删除对应的整份登录数据。

## 已知限制

- Esc 优先用于回到墙面；网站自己的弹窗如果也靠 Esc 关闭，需要用鼠标关。
- 通行密钥（Passkey）在第三方 WKWebView 里不可用，请用密码或验证码登录；也不会自动填入 Safari 钥匙串里保存的密码。
- 流媒体平台可能把每个独立账号存储算作一台新设备，会占用设备数或同时观看数，这是平台规则。
- 正在播放受版权保护（DRM）的视频时，截图是黑的；卡片会保留播放前的截图。
- 插件：不支持和 Mac 上其他 App 通信的插件（如 1Password）；插件的右键菜单和快捷键暂不可用；不能直接从 Chrome 商店安装，也不会自动更新（重新导入新版本即可更新）。广告过滤类插件规则很多，会让主程序多占几百 MB 内存。
- 资源面板读取每个网页的进程用的是 WebKit 的非公开接口，所以不能上架 Mac App Store。

## 开发

| 文件 | 内容 |
|---|---|
| `PeekboardApp.swift` | 入口、菜单和快捷键 |
| `Models.swift` | 账号、卡片、工作区、同站分组、保活设置、存储位置 |
| `AppModel.swift` | 应用状态、放大缩回、休眠唤醒、保活计时、账号和工作区管理、保存 |
| `WebViewPool.swift` | 每个账号一份 `WKWebsiteDataStore(forIdentifier:)`；网页的创建和释放、截图、播放检测、登录弹窗 |
| `WebHost.swift` | 同一个 WKWebView 在卡片（按放大后的尺寸排版再缩小）和全屏之间切换 |
| `Icons.swift` | 网站图标获取和缓存、工作区自定义图标 |
| `ExtensionStore.swift` | 插件的导入、安全检查、权限说明和保存 |
| `ExtensionEngine.swift` | 用 `WKWebExtension` 运行插件：每个账号一个控制器，把卡片桥接成标签页 |
| `ExtensionViews.swift` | 插件管理、权限确认、工具栏按钮 |
| `LoginData.swift` | 可靠地清空和删除账号的登录数据 |
| `ResourceMonitor.swift` | 每个网页进程和共享进程的内存、CPU 采样 |
| `ResourcePanel.swift` | 资源占用面板 |
| `Views.swift` | 卡片墙、分组、选择模式、放大层、底部仪表盘 |
| `Sidebar.swift` | 工作区预览、账号列表、保活菜单 |
| `Sheets.swift` | 添加网站、账号管理、工作区编辑、截图测试 |
| `Migration.swift` | 从原型阶段的旧名字迁移数据 |

脚本：

| 脚本 | 作用 |
|---|---|
| `scripts/build-app.sh` | 编译本机架构的 `build/Peekboard.app`（ad-hoc 签名）。设置 `ARCHS="arm64 x86_64"` 可以编译通用二进制 |
| `scripts/package.sh` | 生成发布用的 `build/Peekboard.dmg`：编译 arm64 和 x86_64 两个架构，用 `lipo` 合成通用二进制，ad-hoc 签名，再打成压缩 DMG（里面有 `Peekboard.app` 和"应用程序"快捷方式，拖进去就装好） |

发布新版本：改 `Resources/Info.plist` 里的版本号，运行 `./scripts/package.sh`，然后把 `build/Peekboard.dmg` 原名上传到 GitHub Release（文件名必须是 `Peekboard.dmg`，下载链接 `releases/latest/download/Peekboard.dmg` 才会一直指向最新版）。只装 Command Line Tools 也能完成全部步骤；没有 Developer ID，所以不做公证。

调试用的环境变量：

- `PEEKBOARD_DATA_DIR=<目录>`：用另一个数据目录启动，不碰正式数据。
- `PEEKBOARD_DEBUG_IMPORT=<插件路径>`：启动后直接打开这个插件的权限确认页。
- `PEEKBOARD_DEBUG=1`：把布局和资源采样信息写进数据目录下的 `debug.log`。

流媒体、多账号和性能的手动验证清单见 [docs/VALIDATION.md](docs/VALIDATION.md)。

## 路线图

- 导入 Arc / Safari 的书签和标签页分组
- 画中画：视频浮在墙面上方
- 每张卡片单独设置保活时间
- 工作区和账号导入导出

欢迎提 Issue 和 Pull Request。

## 许可证

[MIT](LICENSE)
