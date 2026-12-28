# poteto 的 PR 管理方法：学到了什么，哪些能用在 DigUp 上

> 来源说明：本文基于 poteto（Lauren Tan）的公开演讲文字稿、访谈全文稿、X 长文与 pstack 官方 playbook 交叉核实后整理（链接见文末）。她自报的合并数字未经独立审计，且发生在其供职团队的内部仓库，不在公开 GitHub 上，无法用公开 API 复核到具体 PR 清单。引用数字时请带这个口径。

## 1. 先说清“一个月几千个 PR” 是什么

- poteto = Lauren Tan（GitHub [@poteto](https://github.com/poteto)），React Compiler core team 出身，2026 年在 SpaceXSI 的 Grok Bot 团队。
- 她在 AI Engineer CODE 2026 的演讲自报：个人月合并量 2026 年 3 月 68 → 6 月 685 → 10 月 3,127；Grok Bot 团队同期约 227 人贡献、10 月约 10,926 个、生产稳定版约每天一发、回滚率约 0.5%。
- 她在访谈里主动澄清：这些 PR 不是 2,500 个功能，“A lot of the work actually is spent on gardening”（大量工作是园艺：修坏模式、补约束）。
- 这套打法的载体是她开源的 agent 工作流 pstack（在 cursor/plugins 仓库里），靠 cloud agents + 睡眠时自动合并跑起来。数字本身不是目的，她反复强调“shipped 2,500 PRs was not a goal”。

## 2. 核心方法（六条）

### 2.1 验证地基先行：agent 必须能亲手跑起来看结果

> “if an agent can't verify its own work, nothing else matters. You remain the bottleneck, and your whole day will be spent babysitting your agents”

她的优先级是倒金字塔：代码库与 API 质量 > 静态分析（lint / 类型 / 测试 / CI）> 可运行验证 > 文档/规则 > 人工 review。环境搭得越好，agent 的产出越像一个软件工厂；搭不好，再强的模型也只是更快地产生需要人盯的东西。

### 2.2 一个可验证的变化 = 一个 PR；依赖用 stacked PR

- 单位不是 Issue，是“一个可验证的变化”。PR 尽量小、单个可审。
- 有依赖时拆栈：子 PR 的 base 指向父分支，只有栈底对着 trunk。工具链（pstack 的 shipping playbook）按栈底往上逐个合。

### 2.3 Babysit 与 Shipping 分工

- **Babysit**：只把 PR 推到 merge-ready，顺序固定为 冲突 → review threads → CI；flaky 只重跑一次；它**不 rebase、不改 base、更不合并**。
- **Shipping**：只有它能合并。作者不能自验：开绿 CI 和 bot approve 都不算验证，必须由**没写这段代码的独立 verifier**（不同模型族、独立 worktree）在 PR 上留 `PASS / PASS+NOTES / FAIL`，像真人一样跑 parent vs head 对比。
- **Autopilot-full**：一个 owner 管一个 PR 从 build 到 merge，但合并许可来自独立 verifier 的结论 + rebase 后 head 上的绿 CI。

### 2.4 只合连续已验证前缀（ceiling 规则）

- 从栈底往上合，遇到第一个没有 PASS 的 PR 就停（ceiling），不跳过它去合上面的。
- rebase 之后用 `git patch-id` 比对：patch 变了，旧 verdict 作废（仅 test/doc/lint 噪音可保留，但要报告）；`--auto` 只允许给 verdict 覆盖当前 head 的 PR 开启。
- 合完要**读回 PR 状态确认真的落了 trunk**，排队不等于合并。

### 2.5 抽样 review + 把错误变不可能

- 人不逐个审，抽样看重复出现的坏模式；发现重复坏模式就去改环境：加 lint、改类型系统、让同类错误“categorically impossible”，而不是在每个 PR 里重复纠正。
- 代码库是记忆：agent 不会逐个 PR 重构代码，它只会照着已有代码往外扩，所以坏模式会像病毒一样复制扩散——这就是为什么“园艺”是大头工作。

### 2.6 外层循环：triage → repro → fix，每一关都能停线

- 先 triage，再在云端真实构建里复现到同一坏状态两次并留截图/视频证据，然后才写能证明测试、最小修复、开 PR。
- 发版后自动 fuzz， reproducer 开修复 PR 并可自动合并（这些都建立在内层验证可靠的前提上）。

## 3. 不能照搬到 DigUp 的部分

- **抽样 review + agent 自合**：DigUp 的风险是静默数据错误（索引丢行、路径拼写写错、inode move 判错）。抽样漏一次就是用户搜不到文件。引擎 / 爬虫 / watcher / Searcher 必须 100% 人审，抽样只适用于 docs、skill 文案这类低风险改动。
- **把已经验证过的大外部 PR 重切成十几个小 PR**：那是给 agent 新工作用的；对已在 Mac 上验证过的外部 PR（#114、#178），重写成本高于按已有 commit 边界拆栈 + rebase。
- **patch-id 沿用旧 verdict**：patch 语法相同不等于语义相同。#114 rebase 到新 crawl 上之后，必须在新 base 上重跑测试，不能拿旧 PASS 当通行证。
- **Babysit 自动回 review threads**：外部贡献者的 PR，作者不能自答自合，threads 必须由 reviewer/owner 关闭。

## 4. 落到 DigUp 的具体清单

### 4.1 #114 与 #178 的拆栈顺序

- **#114（增量同步，2 个 commits，正好是天然栈界）**
  - 114a 引擎层：`IndexService` 的 scoped sync + `Crawler` 对账 + 路径归一化 + 核心测试（move / 删除 / 根消失）→ base `main`。
  - 114b Mac 接线：`FolderWatcher` 发 JSON 路径、`sync code`、丢事件走全量、`.gitignore` 展开**仅限 code watcher**（落实上游作者的要求）→ base `114a` 分支。
  - 先确认前置 #101/#107 已合，再请作者 rebase；指派 #110 的设计者做 reviewer；owner 必须在其测试集上跑过（注意 `/var` vs `/private/var`、iCloud 路径）才合。Windows 未接新 watcher 可以接受（裸 `sync` 兼容全量），另开 follow-up，不阻塞。
- **#178 → #189（现在的事实栈，但都写着 base=main）**
  - 先把 #189 的 base 改到 #178 的分支上（或只保留其最后一个 commit rebase 到 #178 上）。
  - #178 内部分三段 squash 提交：`Searcher` 核心（`under:`、`segment(id:)`、wordRank tie-break）→ CLI flags（`search/show/status --json`）→ `SKILL.md` + `scripts/install-cli.sh`。#189 作为栈顶：Windows 路径（`C:/`、UNC、大小写不敏感）+ `scripts/install-cli.ps1` + `scripts/check-windows-package.sh` 新步骤。
  - `segment_ref` 要确保 `seg <id>` 在每行 hit 输出（`show` 靠它回读），并加一条钉住输出格式的回归测试——这是 #178 的隐形合同。

### 4.2 CI 矩阵补缺口

现状：`.github/workflows/ci.yml` 只有 macOS + Linux + shell(cargo test on ubuntu)，没有 Windows 引擎 job；`packages.yml` 仅手动触发。

- 新增 `windows-shell` job（在 windows runner 上 `cargo test`），与 macos / linux / shell 并列为 required checks。
- `packages.yml` 增加 `pull_request` 触发（用 `run-packages` label 或路径过滤），让 Windows 打包检查（小写盘符 `--in`、反斜杠 `show`、真实 git worktree `--here`）在 PR 上可见。
- evals（要下模型）不进每次 PR，单独由 label 手动触发，产物留 before/after 对照表。

### 4.3 自动化与模板文件

| 文件 | 动作 |
|---|---|
| `.github/CODEOWNERS` | 新增：引擎与 shell 目录路由到维护者，给审查提供信号 |
| `.github/pull_request_template.md` | 扩写：平台勾选（macOS/Linux/Windows 各跑了什么）、搜索结果变化附 evals 表、无变化写明理由、路径拼写测试清单（`/private/var`、`C:\`、UNC、symlink）、触及 CLI 输出时确认 `seg <id>` 合同 |
| `.github/workflows/labeler.yml` + `.github/labels.yml` | 新增：按路径自动打 `mac/windows/linux/cli/engine/watcher` 标签 |
| `.github/workflows/stale.yml` | 新增：30 天提醒、14 天后关，豁免 `next/enhancement` 标签 |
| `CONTRIBUTING.md` | 新增 Maintainer 一节：verdict 格式（PASS/PASS+NOTES/FAIL + 由谁验的）、patch-id 规则、栈顶 ceiling 规则、babysit/shipping 分工（本地脚本版，不引进云 agent 队列） |

合并方式启用 GitHub 原生 auto-merge（`--squash`）：仅当 required checks 全绿 + owner approve + 有独立于作者的 PASS 评论时开启，不写自定义自动合并 bot。

### 4.4 review 积压处理顺序

1. 先查 #101/#107 合并状态，解锁 #114 的 rebase。
2. #114 指派 reviewer + owner 在自己的测试集验证后合并。
3. #178/#189 重排 base 后在上游跑齐 macOS CI 并手动 dispatch 一次 packages，栈底往上逐个合；每合一个，子 PR 改 base 回 trunk、rebase，patch-id 不符就重验。
4. 其余 open PR 用 labeler 批量打标，超期无回复的走 stale。

## 5. 一句话总结

偷 poteto 的三样：小而可验的栈、独立 verifier 的 PASS、只合连续已验证前缀；扔掉两样：抽样 review 和自合。因为 DigUp 的风险在静默的数据错误，不在 PR 数量。

## 6. 本项目子智能体执行规则（所有子智能体必须遵守）

本项目（DigUp Windows 移植）自本文件落盘起，所有子智能体（包括补充指令送达前已在跑的）一律按以下规则执行：

1. **一个可验证单元一次做完**：只做指派的单一模块/文件集，改动小到可以单测或单次运行验证；不要顺手改无关文件。
2. **Babysit 不合并**：子智能体只做调研或实现，不 commit、不 merge、不 rebase、不切分支（除非主智能体在指派中明确要求）。合入与提交由主会话在验证后执行。
3. **作者不自验**：实现完成后必须明确写出“如何验证、验证结果、未验证项”，结论用 `PASS / PASS+NOTES / FAIL` 三段式自评（仅表示自测结果，不冒充独立验证）；最终合并前由另一个独立 verifier 子智能体按 parent vs head 复验并留结论。
4. **只认连续已验证前缀**：一系列改动中，前一个单元没验过就不要在其上叠加更大的改动；被打回的单元先修或撤下，下游不继续。
5. **改完即重验**：任何文件在验证后又被修改，旧结论作废，必须重跑对应验证（对应 patch-id 规则的本地版）；报告里写明验证针对的 HEAD/文件状态。
6. **引擎类改动不抽样**：索引、搜索、watcher、路径处理等关键路径禁止抽样代替全量核对，禁止猜测分隔符/大小写行为，必须给出代码位置或实测证据；实在无法实测的，列入“未验证项”而不是含糊带过。
7. **证据可复核**：结论必须带文件:行号、命令输出或 URL；数字口径（如合并量、测试数）写清是自报还是实测。
8. **不确定项开头一次声明**：照本项目既有沟通规则，所有未定项在输出开头统一声明，不在文中途打断。

## 7. 出处

- 演讲《All Code Is Slop (Except Mine)》，AI Engineer CODE 2026：https://ai.engineer/code/2026/talks/lauren-tan （视频 https://www.youtube.com/watch?v=O_zcc6Xl12g）
- 演讲文字稿（62 分钟版）：https://www.textpurr.com/transcript/how-i-shipped-2000-prs-last-month-trusting-ai-agentsgrok-botlauren-tan
- Matt Pocock 访谈《Poteto on shipping 1,000's of PR's a month at SpaceX》（含全文稿）：https://www.youtube.com/watch?v=MN9dGgmLyso ，转录 https://mwolf.dev/library/live-poteto-creator-of-pstack-on-shipping-1-000-s-of-pr-s-a-month-at-spacex/live-poteto-creator-of-pstack-on-shipping-1-000-s-of-pr-s-a-month-at-spacex
- X 长文《The Complete Guide to pstack》Pt.1 / Pt.2、 《Loops You Can Trust》：https://x.com/poteto/article/2094457600259842065 ，https://x.com/poteto/article/2097732320606507506 ，https://x.com/poteto/article/2069824386283319343
- pstack 一手文档：https://github.com/cursor/plugins/blob/main/pstack/README.md ，以及 playbooks：babysit / shipping / autopilot-full 与 guide 06-verify-and-ship（同仓 `pstack/skills/poteto-mode/playbooks/` 与 `pstack/docs/guide/` 目录下）
- 数字核查（指出 2,000 / 2,500 口径不一致且均为自报）：https://folkfox.com/pstack-2500-ai-agent-prs-verification
- 个人博客（2014–2020，话题为 Ember/TypeScript/领导力，无后期 PR 方法论）：https://www.no.lol/
