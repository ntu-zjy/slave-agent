# Slave Agent（牛马 Agent）

给互联网打工人的本地工作记忆外挂：白天低打扰记录，晚上把今天能写进日报的事情捞出来。

## MVP 能力

- macOS 原生桌面 App，菜单栏常驻。
- 主窗口默认展示使用指引，工具栏和菜单栏都有设置入口。
- 手动开始、暂停、继续、结束工作记录。
- 麦克风录音切片 + App 内置 whisper.cpp 本机离线语音转文字，不依赖 Siri/听写。
- 可开关键盘检测，把输入片段分段写入本地素材池。
- 前台 App / 窗口标题采样，支持 App 黑名单。
- Quick Capture 手动记录聊天片段、思路和临时结论。
- 可选读取 Git repo 当天 commit message 和 shortstat。
- 本地 JSONL 事件流：`~/Library/Application Support/SlaveAgent/days/YYYY-MM-DD/events.jsonl`。
- App 内置 OpenAI-compatible 客户端生成素材池、日报、站会稿和待跟进事项。

## 用户安装

下载 `牛马 Agent-0.1.0.dmg` 后拖到 Applications 即可。打包版已经内置：

- macOS 原生 App 本体
- whisper.cpp 命令行转写器
- Whisper base 模型
- GGML 后端动态库

用户不需要安装 Python、Homebrew、whisper.cpp、pip 包或模型文件。生成日报时仍需要在设置里填写自己的模型 API Key。

## 开发运行

```bash
./script/build_and_run.sh
```

Codex 桌面 App 里也可以直接点 `Run`。

如果要在开发版里测试本地语音转写，可以运行：

```bash
./script/install_whisper_cpp.sh
```

## 打包

```bash
./script/package_release.sh
```

默认会生成：

- `dist/release/牛马 Agent.app`
- `dist/release/牛马 Agent-0.1.0.dmg`
- `dist/release/牛马 Agent-0.1.0.zip`

本机没有 Developer ID 证书时会使用 ad-hoc 签名，适合本地验证。正式分发时设置 `SIGN_IDENTITY="Developer ID Application: ..."` 后重新打包，并走 notarization。

## 配置模型

打开 App 后点工具栏的 `设置`，或菜单栏里的 `牛马 Agent -> 设置`，然后填写：

- Provider：例如 `openai`、`anthropic`、`openrouter`
- Model：遵循 LiteLLM / OpenHands 模型名，例如 `openai/gpt-4o-mini`
- Base URL：自建网关或 OpenAI-compatible provider 可填
- API Key：存入 macOS Keychain

只有点击“生成日报”时，脱敏后的事件文本才会发送给你配置的 LLM provider。

## 隐私边界

- 键盘检测只在你主动开始记录后工作，可关闭；命中黑名单 App 时不记录。
- 首次开启键盘检测时，macOS 会要求输入监控权限。
- 语音转写使用 App 内置的本地 whisper.cpp；录音不会因为转写被上传到云端。
- 不自动检测会议。
- 不自动发送日报或消息。
- App 黑名单命中时不记录活动文本。
- 敏感词会在进入 Agent 前替换成 `[已脱敏]`。
- 默认转写成功后删除音频，失败音频最多保留 24 小时。

## 本地数据

```text
~/Library/Application Support/SlaveAgent/
  days/YYYY-MM-DD/events.jsonl
  days/YYYY-MM-DD/digest.json
  audio/YYYY-MM-DD/*.wav
```

设置页可以一键打开本地目录或删除今日记录。

## 开发命令

```bash
swift test
./script/build_and_run.sh --verify
./script/build_and_run.sh --logs
./script/package_release.sh
```
