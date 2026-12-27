# DigUp PR #178 验收报告

**结论：暂缓直接合并。** 关键词、范围过滤、代码与普通文档联合搜索和全文读取可用。跨库片段编号有歧义，单文件统计和联合排序也需要修复。建议先保留这些失败用例，再在隔离分支上修复复测。

## 版本与结果

2026-12-27 在 Apple Silicon Mac 上用 Swift 6.4、macOS 26.5 SDK 和本地 EmbeddingGemma 2 Q8 模型副本运行。检查时 [#178](https://github.com/ARahim3/DigUp/pull/178) 仍开放。用两个独立基线区分 PR 的影响。

| 版本 | DigUpKit | LlamaRuntime | 独立 CLI 检查 | 常驻服务普通路径 |
|---|---:|---:|---:|---|
| 官方 dc2651a | 118/118 | 7/7 | 5/5 | 通过 |
| 官方 PR 573e391 | 120/120 | 7/7 | 31/34 | 通过 |
| 自定义 c0f2530 | 116/116 | 7/7 | 5/5 | 通过 |
| 自定义 c0f2530 加 #178 补丁 | 118/118 | 7/7 | 31/34 | 通过 |

原版仅跑共有的 5 项。候选版增加 29 项。两组另做跨版本测试，分别由旧版建库、新版查询并同步改名和删除、旧版再读文档库与代码库。两组均为 33/36，新增的两项回读全部通过，同样的三项失败。此处为合成小数据，未测试个人索引迁移、实际界面或性能增幅。

## 三项可复现问题

1. **高优先级，按编号读错文件。** 两库各自编号。代码搜索命中 demo.py，编号 2，执行 `show 2` 却得到 first.txt 文档，退出码为 0。显式 `show 2 --code` 正确。原 PR 的 Skill 指导调用者直接传编号，AI 可能把无关内容当作答案。建议命中返回库标识，重号且未指定库时要求消歧。见 [main.swift 552–556](https://github.com/ARahim3/DigUp/blob/573e391837160e52af5ac8319fc5c58d1ce8600f/Sources/digup/main.swift#L552-L556)。
2. **单文件统计漏计。** `search --in first.txt` 命中，父文件夹统计 1 个片段，`status --in first.txt` 却显示 0。状态查询按目录前缀匹配。建议为文件使用精确路径，并保持与搜索相同的路径规则。见 [IndexStore.swift 53–59](https://github.com/ARahim3/DigUp/blob/573e391837160e52af5ac8319fc5c58d1ce8600f/Sources/DigUpKit/IndexStore.swift#L53-L59)。
3. **改变数量会改变第一名。** 同一查询 `search moonquartz --keyword --all` 使用 `-n 1` 第一名是 second.txt，改成 `-n 2` 第一名变成 first.txt。两项得分同为 2，联合排序按片段编号打破平局，覆盖了库内关键词排名。建议保留库内排名并验证不同数量返回的共同前缀。见 [main.swift 459–463](https://github.com/ARahim3/DigUp/blob/573e391837160e52af5ac8319fc5c58d1ce8600f/Sources/digup/main.swift#L459-L463)。

## 其他观察

- 无模型对照下普通语义查询报缺少模型，关键词查询、按路径及指定库读片段仍成功。中文与空格、相似目录名、重复范围、符号链接、空目录、缺失路径、模拟 worktree、强匹配过滤和旧版 code: 语法已覆盖。缺失路径返回空数组。
- 常驻服务在普通路径可搜索、退出、重新启动并读回预览。在 /private/tmp 下，官方原版与 PR 版均出现直接搜索命中、服务返回空数组的现象。服务上报 /tmp 路径，疑似路径别名导致。单列为既有问题。
- 补丁直接应用，无冲突。菜单栏与活动窗口代码没有变化，IndexActivityTests 通过。未启动图形应用。未改数据库结构或依赖。PR 安装脚本会覆盖同名 CLI 和 Claude/Gemini 技能，仅审查，未执行。
- 本地 Git 标签 `backup/pre-pr178-c0f2530` 已在独立目录恢复并验证。标签仅覆盖 Git 跟踪文件。模型、应用、个人索引和设置独立于代码。

## 复测

按[项目验证技能](../.agents/skills/verify-digup/SKILL.md)操作。官方基线 dc2651ad8299160bbe91e972f857e1a1599a8419，PR 头 573e391837160e52af5ac8319fc5c58d1ce8600f，自定义基线 c0f253020c5c6904458309c1577d27eb1f65614b。自定义候选只应用这两个官方提交之间的差异。

本机原始记录位于 `.dev/verification/pr178-573e391/`，由 Git 忽略。current、pr178、custom、patch 分别对应上表四行。独立检查目录依次为 run-current、test2、run-custom、run-patch。跨版本为 run-pr178、run-combined。每组 checks.json 给出判定，commands.jsonl 保存输入输出，build.json 标识二进制。普通路径和别名对照分别见 *.normal.jsonl 和 *.alias.jsonl。
