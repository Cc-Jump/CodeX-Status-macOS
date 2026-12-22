# CodeX Status

在 Mac 菜单栏查看 Codex 的剩余额度和下次重置时间。切到其他应用后，任务完成时会出现蓝色边缘光，需要你审批或回答时会有橙色短闪。两类提醒各有独立提示音。

**简体中文 · macOS 14 及以上 · Swift 6 · MIT**

本项目基于 [Chime 4 Breakfast](https://github.com/onekapisch/chime-4-breakfast) 开发，与 OpenAI 没有隶属关系。

## 下载安装

**[下载 macOS 通用安装包（DMG）](https://github.com/Cc-Jump/CodeX-Status-macOS/releases/latest/download/CodeX-Status.dmg)** · [版本说明与 SHA-256 校验](https://github.com/Cc-Jump/CodeX-Status-macOS/releases/latest)

支持 Apple 芯片和 Intel Mac。打开磁盘映像，将 CodeX Status 拖入「应用程序」，推出映像后从「应用程序」启动。

> 1.2.6 使用临时签名，未经 Apple Developer ID 签名或公证。首次打开时，macOS 可能提示无法验证开发者。仅在确认来源可信、文件完整后，按 [Apple 官方指引](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中选择「仍要打开」。

## 开始使用

1. 打开并登录 Codex 桌面应用，再启动 CodeX Status。点菜单栏圆环查看额度、重置卡和下次重置的本地时间。菜单栏空间不足时，再次打开应用可调出控制面板。
2. 若看到「去设置」，在「系统设置 → 隐私与安全性 → 辅助功能」中允许正在使用的这份应用。此权限用于识别审批与提问控件，也支持本地任务记录不可用时的备用检测。
3. 点「测试提醒」检查输出。验证自动提醒时，请发送一次真实本地任务，切到 Finder 等待结束。
4. 点「设置…」或向下滚动，可单独开关完成提醒、关注提醒、通知横幅、免打扰和登录时启动。点「返回顶部」即可回到额度。

| 控件 | 用途 |
| --- | --- |
| 圆环与刷新 | 显示各 Codex 额度窗口中最低的剩余百分比。临时读取失败时保留仍然有效的数据，过期或未提供的值显示「—」。重置时间取服务返回的最近一次未来重置。 |
| Codex 提醒 | 电源按钮控制监测。关闭后仍可查看额度和手动试听。 |
| 闪光 | 开关边缘光并调整亮度。在 Codex 内通常只播放声音。蓝光按设计在无操作时持续轻呼吸，操作后淡出。橙光采用短促脉冲。 |
| 提示音 | 完成可选澄音、星滴、月弧、远汀。关注可选晶格、引力。点播放按钮试听。 |
| 免打扰 | 支持跨午夜。起止时间相同表示全天。「仅静音」保留已开启的视觉提醒，「关闭所有提醒」同时关闭声音、光效和横幅。 |
| 更多 | 预览星海蓝和暮霞橙、查看或清空本次运行的最近活动、退出。 |

## 从源码构建

需要带 macOS 26 SDK 的 Xcode、XcodeGen 和 Python 3。使用 Homebrew 时可执行 `brew install xcodegen`。如果 Xcode 安装在其他位置，请调整路径。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -project Chime4Breakfast.xcodeproj -scheme Chime4BreakfastApp \
  -configuration Release -destination 'platform=macOS' -derivedDataPath .build build
open ".build/Build/Products/Release/CodeX Status.app"
```

只运行一份 CodeX Status，避免重复提醒。长期使用时可先把应用移到「应用程序」再授权。默认使用本地临时签名，重新构建后系统可能要求再次授权。调试版名称为 CodeX Status Dev，偏好和授权独立。

运行 `./scripts/check.sh` 可检查本地化、构建标识、自动测试和 Release 构建。可选的音频检查 `python3 scripts/check-custom-cues.py` 需要 NumPy 和 FFmpeg。运行 `./scripts/build-release.sh` 可生成磁盘映像。默认使用临时签名。要使用 Developer ID 签名并提交 Apple 公证，请按脚本说明配置 `DEVELOPER_ID` 和 `NOTARY_PROFILE`。

## 支持范围和已知限制

- 支持 Mac 上的 Codex 桌面本地任务，包括集成桌面端的工作窗口。独立 CLI 会话、自动化和子任务的记录不参与提醒。浏览器和云端任务不在支持范围内。
- 额度需要可用且已登录的 Codex 命令行工具，桌面应用内附的工具也可使用。服务器可能不提供重置卡或时间。
- 完成提醒优先使用本地任务记录，也能根据打开的聊天窗口里「停止」及回复操作按钮的变化识别完成。没有匹配记录时，请让该窗口保持在任务页面。
- 审批与提问提醒依赖窗口中的按钮。窗口被关闭、应用版本或控件文案变化都可能导致漏报。桌面端使用相同控件的其他对话也可能被识别。
- 当窗口没有公开任务标识时，程序按开始和结束时间配对两路信号。多个窗口几乎同时开始和结束时，仍可能误判。所有审批和回答都由用户在 Codex 内完成。
- 曾有无操作时蓝光提前消失的反馈，仍在排查。锁屏和睡眠时停止绘制。

## 隐私与许可

请阅读[数据与权限说明](SECURITY.md)。报告问题时只需提供版本、复现步骤和预期结果，请勿上传聊天记录、账户信息或原始日志。

保留 [Chime 4 Breakfast 的 MIT 许可](LICENSE) 和 [Codex Status Bar 的 MIT 声明](THIRD_PARTY_LICENSES/Codex-Status-Bar-MIT.txt)。[六款提示音](Sources/Chime4BreakfastApp/Resources/Sounds/NOTICE.md)为原创合成音。工程内沿用部分上游模块名称。
