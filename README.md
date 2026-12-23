# CodeX Status

Codex 在后台完成任务时，屏幕边缘会亮起蓝光。需要你审批或回答问题时，会闪橙光。

点开菜单栏的圆环，查看剩余额度、重置卡和下次重置时间。

[下载 macOS 安装包（DMG）](https://github.com/Cc-Jump/CodeX-Status-macOS/releases/latest/download/CodeX-Status.dmg) · [版本说明与校验文件](https://github.com/Cc-Jump/CodeX-Status-macOS/releases/latest)

## 安装

macOS 14 及以上 · 简体中文 · Apple 芯片和 Intel 通用（Intel 版尚未实机测试）

1. 打开 DMG，把 CodeX Status 拖到「应用程序」，然后推出磁盘映像。
2. 登录 Codex 桌面端，再从「应用程序」打开 CodeX Status。
3. 如果看到「去设置」，在「系统设置 → 隐私与安全性 → 辅助功能」里勾选 CodeX Status。这项权限用于识别审批和提问按钮。

> 1.2.6 使用临时签名，未经 Apple Developer ID 签名或公证。如果 macOS 提示无法验证开发者，请先核对下载来源和文件校验值，再按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 操作。

如果菜单栏里找不到圆环，再打开一次 CodeX Status 就能调出面板。

## 提醒

Codex 在前台时通常只播放提示音。切到其他应用后，蓝光会缓缓明灭，动鼠标或敲键盘后淡出。审批和回答都在 Codex 里完成。

- 点「测试提醒」检查声光效果。要试自动提醒，给 Codex 发个本地任务，再切到 Finder 等它完成。
- 面板上可以调亮度、试听和更换提示音。完成提醒有四款，关注提醒有两款。
- 点「设置…」分别开关两类提醒，也能设置通知横幅、免打扰和登录时启动。
- 免打扰可以跨午夜，起止时间相同表示全天。选「仅静音」会保留已开启的闪光和横幅。
- 「更多」里可以预览星海蓝和暮霞橙，查看或清空最近活动，也可以退出应用。

## 额度

有多个额度周期时，圆环显示最低的剩余比例。「下次重置」取各周期中最早的重置时间，按本地时区显示。关闭提醒后，额度仍会刷新。

额度由已登录的 Codex 命令行工具读取，桌面端自带的就可以。刷新失败时保留上次的有效读数，过期后显示「—」。Codex 有时不提供重置卡数量或重置时间。

## 已知限制

- 仅支持 Codex 桌面端的本地任务，不支持独立 CLI 会话、自动化、子任务、网页端或云端任务。
- 找不到本地任务记录时，应用会根据「停止」和回复按钮的变化判断任务是否结束。这时要让窗口停留在任务页面。
- 窗口关闭或按钮改版后，审批和提问可能漏报。其他对话里的同名按钮也可能触发提醒。
- 如果窗口没有提供任务编号，多个任务又几乎同时开始和结束，提醒可能会重复或遗漏。
- 锁屏或睡眠时暂停闪光。静置时蓝光偶尔会提前熄灭，还在排查。

## 从源码构建

需要 Xcode（含 macOS 26 SDK）、Swift 6、XcodeGen 和 Python 3。可以用 `brew install xcodegen` 安装 XcodeGen。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -project Chime4Breakfast.xcodeproj -scheme Chime4BreakfastApp \
  -configuration Release -destination 'platform=macOS' -derivedDataPath .build build
open ".build/Build/Products/Release/CodeX Status.app"
```

同时运行两份可能导致重复提醒。建议把应用移到「应用程序」后再授权。使用临时签名时，重新构建后可能需要再次授权。调试版 CodeX Status Dev 的设置和权限独立。

- `./scripts/check.sh` 检查本地化和构建标识，运行测试并构建 Release 版。
- `python3 scripts/check-custom-cues.py` 检查提示音，需要 NumPy 和 FFmpeg。
- `./scripts/build-release.sh` 生成 DMG，默认使用临时签名。使用 Developer ID 签名并提交公证时，按脚本说明配置 `DEVELOPER_ID` 和 `NOTARY_PROFILE`。

## 隐私与许可

[数据与权限说明](SECURITY.md)。反馈问题时，请勿上传真实对话、账号信息或原始日志。

[Chime 4 Breakfast · MIT](LICENSE) · [Codex Status Bar · MIT](THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt) · [原创提示音](Sources/Chime4BreakfastApp/Resources/Sounds/NOTICE.md)
