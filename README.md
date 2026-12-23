<p align="center">
  <img src="lib/assets/logo.png" alt="Lce Music 图标" width="120" height="120" />
</p>

<h1 align="center">Lce-Music</h1>

<p align="center">
  <strong>用 Flutter 开发的第三方音乐播放器</strong><br />
  酷狗与网易云搜索 · 本地音乐 · 逐字歌词 · 播放队列管理
</p>

<p align="center">
  <a href="https://github.com/yahh8520/Lce-Music/releases/latest"><img src="https://img.shields.io/github/v/release/yahh8520/Lce-Music?label=Release" alt="最新版本" /></a>
  <img src="https://img.shields.io/badge/Flutter-3.47.2-02569B?logo=flutter&amp;logoColor=white" alt="构建使用 Flutter 3.47.2" />
  <a href="update.md">更新记录</a> · <a href="https://github.com/yahh8520/Lce-Music/releases">历史版本</a>
</p>

Lce Music 基于 [umr-xiaomai/kgka_Music_hl](https://github.com/umr-xiaomai/kgka_Music_hl) 进行调整，感谢原作者和贡献者。在线内容来自第三方服务，歌曲的可用性、实际音质和下载权限取决于音源及账号权益。

## 下载与安装

在 [最新 Release](https://github.com/yahh8520/Lce-Music/releases/latest) 的 **Assets** 中按设备选择文件。升级前建议备份本地歌单和下载目录。

| 平台 | 选择文件 | 安装方式 |
| --- | --- | --- |
| Android ARM64 | `lce-music-android-v*.apk` | 下载并打开正式签名 APK。若提示签名冲突，先核对已安装版本和备份，避免直接卸载丢失数据。 |
| macOS | `lce-music-macos.zip` | 解压后将 `Lce Music.app` 拖入「应用程序」。此构建未经过 Apple 公证。 |
| Windows x64 | `lce_music_windows_x64_v*.zip` | 完整解压后运行 `lce_music.exe`，保留同目录的 DLL 和 data 文件夹。 |
| iOS | `lce_music.ipa` | 未签名，需使用自己的签名和有效描述文件安装。 |

`lce-music-update.json` 供 Android 应用检查更新使用。Linux 和 Web 保留工程目录，当前发布流程只提供上表四个平台的安装包。

## 4.2.0 使用指南

- **桌面控制**　长按 Android 桌面空白处，在「小部件」中找到 Lce Music。4×1 可控制播放，4×2 和 4×4 还可切歌、查看进度。点击封面进入播放页。登录后，支持收藏的酷狗歌曲会显示爱心。
- **浏览歌词**　点击播放主页的歌词进入歌词页。拖动预览，点歌词文字跳到对应时间，点「回到当前歌词」恢复跟随。若整首歌的歌词偏早或偏晚，在播放页「更多 → 歌词校准」中每次调整 0.2 秒，按歌曲和音源单独保存。
- **选择音质**　在「设置 → 播放」中分别设置默认音质和下载音质。「自适应音质」默认关闭，开启后移动网络或蓝牙播放时会把无损调整到 320K。可单独允许蓝牙无损，移动网络仍会降档。「智能音质」用于在播放失败时尝试较低档位。
- **找回下载**　升级后若列表不全，在 Android「已下载」页右上角授权访问音乐，再检查原下载目录。缓存管理中可分别设置有损和无损缓存上限、选择下载文件名格式。

## 功能截图

| 首页推荐 | 播放器 | 歌词 |
|:-------:|:------:|:----:|
| ![首页](screenshots/home.jpg) | ![播放器](screenshots/player.jpg) | ![歌词](screenshots/lrc.jpg) |

| 个人库 | 搜索页 | 歌单详情 |
|:------:|:------:|:--------:|
| ![我的](screenshots/library.jpg) | ![搜索](screenshots/search.jpg) | ![歌单](screenshots/playlist.jpg) |


---

## ✨ 核心功能

### 🎵 音乐播放

- **多音质切换** — 标准 (128K) / 高品质 (320K) / 无损 (FLAC) 三种音质
- **智能降级** — 开启后播放失败时逐档尝试可用音质
- **后台播放** — 支持 Android 通知栏控制及锁屏播放
- **播放队列** — 支持搜索、移除、长按拖动排序、指定下一首和保存为歌单，清空时保留当前曲目
- **播放模式** — 列表循环 / 随机播放 / 单曲循环
- **倍速播放** — 支持 0.5x ~ 3.0x 变速播放
- **音频均衡器** — 7 种预设音效（流行、摇滚、人声、低音、古典、电子、平板）
- **低音增强** — 0~100% 强度可调
- **定时停止** — 支持按时间或当前歌曲播放完毕后自动停止

### 🎤 歌词

- **逐字歌词** — 支持 KRC 格式的逐字高亮歌词
- **歌词翻译** — 支持翻译和罗马音显示
- **桌面歌词** — Android 悬浮歌词，暂停 5 秒后隐藏，恢复播放后重新显示
- **歌词交互** — 选句跳转、字号调整、翻译偏好记忆及逐曲校准
- **本地歌曲歌词** — 优先读取同名 LRC 和内嵌时间歌词，缺失时自动联网匹配并缓存，后续可离线显示

#### 本地歌曲如何显示歌词

1. 在 Android 的「我的 → 本地音乐」中授权读取音频并扫描歌曲。
2. 播放歌曲时，先尝试读取可访问的同名 `.lrc` / `.LRC` 文件和音频内嵌时间歌词；LRC 支持 UTF-8、带 BOM 的 UTF-16 和 GBK 编码。
3. 没有可用时间歌词时，先读取已缓存的匹配结果，再按歌曲名、歌手和时长联网查找歌词。成功匹配后自动保存，下次播放无需再次联网。

匹配依赖音频标签；标签缺失时会尝试从文件名识别。信息不足或找不到对应录音时不会强行套用其他版本的歌词。网络请求失败不会缓存为空结果，下次播放会重试；只有普通文本内嵌歌词时，会在没有匹配结果的情况下展示该文本。Android 的文件访问权限可能影响同目录 LRC 的读取。

### 🔍 搜索与发现

- **多平台搜索** — 支持酷狗 + 网易云音乐双源搜索
- **网易云歌曲** — 支持查看详情、设为下一首和下载可用的完整音源，试听片段仅供播放
- **搜索建议** — 实时搜索联想
- **热搜关键词** — 分类展示热门搜索
- **搜索历史** — 本地保存，支持标签式快捷搜索
- **每日推荐** — 个性化歌曲推荐
- **推荐歌单** — 热门歌单浏览
- **FM 电台** — 推荐电台 + 分类电台

### 📚 音乐库管理

- **歌单管理** — 创建 / 收藏 / 重命名 / 排序 / 批量删除
- **歌单分享** — 一键复制歌单歌曲列表到剪贴板
- **歌单导入** — 通过 ID 导入他人歌单
- **跨平台歌单导入** — 在「我的」粘贴 QQ 音乐 / 网易云歌单分享链接，可新建或选择目标歌单，查看导入进度和未匹配结果
- **歌单内搜索** — 从搜索结果点歌，仍按完整歌单播放
- **收藏歌曲** — 我喜欢 / 收藏管理
- **云盘** — 个人云盘音乐存储
- **专辑商店** — 新专辑浏览

#### 导入 QQ 音乐自建歌单

1. 在 QQ 音乐中把要导入的歌单设为公开，使用「分享」复制歌单链接或整段分享文本。
2. 登录 Lce Music 的酷狗账号，打开「我的 → 导入 QQ / 网易云歌单」，粘贴内容后点击「解析歌单」。
3. 确认歌单名称和歌曲数量，选择新建歌单或已有的自建歌单，再点击「开始导入」。
4. 完成后查看新增、已存在、未匹配及请求失败的数量；未匹配和失败歌曲可以展开查看。可停止导入，也可重新导入以重试失败项。

QQ 导入支持短链接和歌单详情链接，直接读取公开歌单并分页获取歌名、歌手和时长，再匹配到当前曲库。目标歌单已有歌曲按 hash 跳过，源歌单中同名但不同歌手的歌曲会分别匹配。私密、失效或不可读取的歌单会提示错误；部分歌曲不可读取时会显示原始数量与可读取数量的差异。网易云分享链接继续使用服务器解析。

### 📥 下载与缓存

- **下载管理** — 支持并发下载、断点续传、进度追踪
- **播放缓存** — 有损和无损缓存独立管理，默认上限分别为 300 MB 和 800 MB
- **数据缓存** — SWR（Stale-While-Revalidate）策略，分级 TTL
- **缓存可视化** — 数据缓存 / 下载 / 播放缓存大小查看与清理

### 🎨 个性化

- **Material You** — 支持 Dynamic Color，8 种预设种子色
- **深色模式** — 跟随系统或手动切换
- **自定义背景** — 支持从相册选取图片作为全局背景，可调透明度
- **自定义 API** — 支持配置自定义 API 地址

### 📊 数据统计

- **播放历史** — 最近播放歌曲记录（最近 500 首）
- **播放统计** — 累计播放次数、听歌时长
- **Top 榜单** — 最常听歌手 / 歌曲 Top 10

---

## 🏗️ 技术栈

| 类别 | 技术 |
|---|---|
| **框架** | Flutter 3.47.2（与自动构建一致） |
| **语言** | Dart `^3.11.5` |
| **音频播放** | `just_audio` — 低延迟音频引擎 |
| **后台播放** | `audio_service` — 通知栏控制 & 后台保活 |
| **音频焦点** | `audio_session` — 系统级音频焦点管理 |
| **HTTP** | `http` (API 请求) + `dio` (文件下载) |
| **持久化** | `shared_preferences` 保存偏好，文件存储保存数据缓存和播放快照 |
| **状态管理** | `ChangeNotifier` + `AnimatedBuilder`（原生方案） |
| **路由** | Navigator 1.0 |
| **设计系统** | Material 3 (Material You) |
| **代码规范** | `flutter_lints` |

---

## 📐 架构设计

```
┌─────────────────────────────────────┐
│              UI Layer               │
│   Pages · Widgets · AppTheme        │
├─────────────────────────────────────┤
│           Controllers               │
│   Auth · Player · Download · Theme  │  ← ChangeNotifier
├─────────────────────────────────────┤
│            Services                 │
│   MusicApi · CacheService           │
│   DownloadService · AudioHandler    │
├─────────────────────────────────────┤
│              Core                   │
│   ApiClient (HTTP + 重试 + Session) │
├─────────────────────────────────────┤
│             Config                  │
│   AppConfig · Models                │
└─────────────────────────────────────┘
```

- **分层清晰** — UI → Controller → Service → Core，单向依赖
- **手动 DI** — 构造函数注入，无第三方 DI 框架
- **SWR 缓存** — 先返回缓存数据，后台刷新，失败回退缓存
- **自动重试** — 读取失败按策略重试，创建歌单、加歌等写操作不自动重发
- **Session 管理** — `X-Kg-Session-Id` 持久化，自动恢复登录

---

## 🚀 快速开始

### 环境要求

- 建议使用与 GitHub Actions 一致的 Flutter 3.47.2，Dart 版本约束见 [pubspec.yaml](pubspec.yaml)。
- 安装 Git 和 Git LFS，以获取图标等二进制资源。用 `flutter doctor` 检查目标平台工具链。
- Android 构建使用 JDK 17 和 Android SDK 37。Apple 平台构建需要 macOS 和 Xcode，Windows 构建需要 Visual Studio 的 C++ 桌面开发工作负载。

### 安装与运行

```bash
git lfs install
git clone https://github.com/yahh8520/Lce-Music.git
cd Lce-Music
git lfs pull
flutter doctor
flutter pub get
flutter devices
flutter run
```

### 验证与构建

```bash
flutter analyze --no-fatal-infos --no-fatal-warnings
flutter test
```

选择目标平台，在对应的开发环境执行构建命令。

| 平台 | 命令 |
| --- | --- |
| Android ARM64 | `flutter build apk --release --target-platform android-arm64` |
| macOS | `flutter build macos --release` |
| Windows x64 | `flutter build windows --release` |
| iOS | `flutter build ios --release --no-codesign` |

Android 本地发布签名由 `android/key.properties` 指定，请勿提交密钥或密码。缺少正式签名时本地构建可能回退到调试签名，无法覆盖安装正式版。

### 本地歌词回归测试

```bash
flutter test test/local_lyrics_test.dart
```

覆盖 LRC 编码、MP3 / FLAC 内嵌歌词、联网匹配、缓存离线复用、文件替换后缓存失效，以及同名翻唱和不同录音版本的排除。测试夹具为生成的短音频，不依赖个人音乐文件。

### 歌单导入回归测试

```bash
flutter test test/playlist_import_test.dart
```

覆盖 QQ 短链接跳转、分页、同名不同歌手、重复歌曲、停止导入、写入失败，以及新建歌单到显示导入结果的界面流程。自动化测试使用模拟服务，不会修改真实账号的歌单。

### 编译环境变量

| 变量 | 说明 | 默认值 |
|---|---|---|
| `KA_MUSIC_API_BASE_URL` | 自定义默认 API 地址 | `https://music.api.hoilai.cn` |
| `KA_MUSIC_DEBUG_LYRICS` | 启用歌词调试日志 | `true` |

```bash
# 编译时指定环境变量示例
flutter run --dart-define=KA_MUSIC_API_BASE_URL=https://your-api.com
```

---

## 📁 项目结构

```
lib/
├── main.dart                 # 应用入口
├── assets/
│   └── logo.png              # App Logo
├── config/
│   └── app_config.dart       # 全局配置（API 地址、缓存大小等）
├── core/
│   └── api_client.dart       # HTTP 客户端（重试、Session）
├── controllers/
│   ├── auth_controller.dart  # 登录认证
│   ├── player_controller.dart# 播放引擎
│   ├── download_controller.dart # 下载管理
│   └── theme_controller.dart # 主题管理
├── models/
│   ├── music_models.dart     # 音乐领域模型
│   └── app_version.dart      # 版本更新模型
├── services/
│   ├── music_api.dart        # API 接口封装
│   ├── cache_service.dart    # 数据缓存（SWR）
│   ├── download_service.dart # 文件下载服务
│   ├── music_audio_handler.dart # 后台音频服务
│   └── ...                   # 其他服务
└── ui/
    ├── app_theme.dart        # 主题定义
    ├── adaptive_layout.dart  # 响应式布局
    ├── pages/                # 页面
    │   ├── home_page.dart    # 首页
    │   ├── player_page.dart  # 播放器
    │   ├── library_page.dart # 我的
    │   ├── search_page.dart  # 搜索
    │   └── ...               # 其他页面
    └── widgets/              # 可复用组件
        ├── mini_player.dart  # 迷你播放栏
        ├── artwork.dart      # 封面组件
        └── ...               # 其他组件
```

---

## 自动构建与发布

合并到 `master` 后，[GitHub Actions](https://github.com/yahh8520/Lce-Music/actions) 自动构建四个平台并保存产物。发布时，确认主分支构建通过，再为同一提交推送与应用版本一致的标签（如 `v4.2.0`）。

标签构建会将各平台产物上传至同一 [Release](https://github.com/yahh8520/Lce-Music/releases)。Android 工作流校验签名及标签版本，随后从 [update.md](update.md) 的同名版本段生成更新清单。

## 使用说明

本项目仅供学习交流使用，请勿用于商业用途。

---

<p align="center">
  <sub>Made with XiaoMai and Flutter</sub>
</p>
