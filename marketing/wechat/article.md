# 下班前 3 分钟，把今天能写的事捞出来

![牛马 Agent 宣传图](../assets/hero-generated.png)

每天最难写日报的时候，往往不是没干活，而是想不起来今天具体推进了什么。

聊天里对齐过的结论、会议里临时定下的风险、写代码时顺手修掉的小问题、下午突然冒出来的 blocker，到了下班前经常只剩一句模糊的“今天挺忙的”。

牛马 Agent 想解决的就是这个缝隙：白天低打扰记录，晚上把能写进日报的事情捞出来。

## 它适合谁

适合每天要写日报、周报、站会稿，又不想手动维护流水账的人。

适合项目推进、需求排查、研发协作、客户沟通这些“事情很多但散在各处”的工作。

也适合那些经常下班前坐在工位前，努力回忆“我今天到底干了啥”的互联网打工人。

## 它怎么工作

打开牛马 Agent 后，你可以按需开启键盘记录和语音记录。

![牛马 Agent 使用指引](../assets/screenshots/release-guide.png)

它会把这些信息收进本地素材池：

- Quick Capture 手动记录的聊天结论和临时想法
- 语音切片转写出的会议、口述、讨论内容
- 键盘片段和前台 App / 窗口标题
- 当天 Git commit message 和 shortstat

![今日时间线](../assets/screenshots/release-timeline.png)

下班时点击生成日报，它会整理出：

- 今日完成事项
- 沟通协作记录
- 排查和技术细节
- 风险与 blocker
- 明日计划
- 日报草稿、站会稿和待跟进事项

![日报素材池](../assets/screenshots/release-materials.png)

![日报与站会稿](../assets/screenshots/release-reports.png)

## 零环境版本

这次打包版重点做了“拿来就用”。

用户不需要安装 Python，不需要 Homebrew，不需要自己装 whisper.cpp，也不需要手动下载模型文件。

DMG 里已经包含：

- macOS 原生 App
- whisper.cpp 转写器
- Whisper base 模型
- GGML 后端动态库

拖到 Applications，打开 App，配置模型 API Key，就可以开始记录。

## 隐私边界

牛马 Agent 的默认原则是：本地优先，由你触发。

语音转写在本机离线完成。录音不会因为转写被上传到云端。

API Key 存入 macOS Keychain。

只有你点击“生成日报”时，脱敏后的文本才会发给你配置的模型 provider。

你也可以配置敏感词、App 黑名单，或者一键删除今天的本地记录。

![模型与隐私设置](../assets/screenshots/release-settings.png)

## 一天的真实用法

早上：打开 App，点开始记录。

白天：该开会开会，该写代码写代码。重要结论可以丢进 Quick Capture。

下班前：点生成日报，得到素材池、日报草稿和站会稿。

最后：按自己的语气微调一下，发出去。

## 它不是要替你工作

它只是把你已经做过的事保存下来。

不再靠临下班前的记忆力硬撑，也不再把半小时花在“润色今天很忙”上。

如果你的日报本质上是在证明“今天确实在推进事情”，牛马 Agent 会让这件事轻一点。

## 下载与说明

当前版本：0.1.0

系统要求：Apple Silicon macOS 14+

安装方式：下载 DMG 后拖到 Applications。

正式公开分发前，建议使用 Developer ID 证书签名并完成 notarization。
