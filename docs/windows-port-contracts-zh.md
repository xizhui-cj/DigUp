# Windows 移植对齐合同（所有子智能体开工前必读）

> 与 `docs/poteto-pr-management-zh.md` 第 6 节一起读。本文件是接口的唯一冻结版：任何一路不得单方面改名、改语义、改字段；确需改动先报告主指挥，由主指挥改本文件并通知全队后才生效。每路完成后在报告里写明自己对齐了哪几条、与现文件有无偏差。

## 1. 状态快照（shell `status.rs` → 前端）

- 旧字段全部保留：`line/progress/caveat/indexing/files/searchable/pending/unfinished/measuring/paused/heldUntil/leftOut/badge/busy/activity/model`。
- 新字段：`failed`、`omissions`、`code{indexing,files,searchable,pending,failed,leftOut,omissions}`、`pipeline{stages:[{stage,paths}],recent:[{path,state,note,at}]}`。
- `omissions` 结构：`{[folder]:{reason:{ext:{count,folders,paths≤3}}}}`，与 helper 的 `omission_groups` 一一对应，不另造结构。
- `activity` 字符串取值沿用现行集合并新增 `"scanning"`；**不采用** beta.3 的 `"syncing"` 字符串（本地前端与测试已按 scanning 对齐）。
- 暂停语义不变：`paused=true` 时 `line` 走 Paused 分支，活动页 Pause 按钮调 `pause_indexing({paused})`（参数名与现有 settings 调用逐字一致）。

## 2. 索引事件（Swift helper → Rust status）

- sync 事件：`left_out` 与 `omission_groups` 必须无条件捕获（禁止与 `new>0` 互斥丢弃）；计数含 `failed/code_failed`（以 Swift 发射字段名为准，改名先报告）。
- 代码索引事件独立进 `code{}` 子对象，不污染主索引字段。
- `file_activity{path,stage,active,code}` 进 `pipeline.stages`；`queued/file/rest` 进 `pipeline.recent`（上限 50、按 path 去重、最新在前）；`exit/ended` 清 stages。
- `index_progress` 是本地独有事件（beta.3 没有），保留不删。

## 3. scanning 合同（beta.3 缺口补齐）

- 生产者（Crawler → Indexer → IndexService）：事件 `{"event":"scanning","checked":<int>,"root":<string|null>,"code":<bool>,"done":<int>}`，`done` 与 `checked` 同值（status.rs 按 checked/done 双收）。
- Indexer.sync 新增可选 progress 参数透传给 Crawler，与 `changedPaths` 参数并存，语义一字不改（nil=全量、[]=空操作）。
- 节流按 beta.3 原文核对（约 250ms 一发），数值出处写进报告。
- 消费者：status.rs 以 `Scanning{done,total}` 承载，total 缺失按 0；文案 "Checking folders…"；sync 事件到达时 Scanning→Idle。

## 4. watcher → helper 增量接线（#114 Windows 侧）

- `FolderWatcher::start` 签名：`(folders, skipped, ignore, quiet, longest, expand_git_markers: bool, changed: Fn(Vec<PathBuf>, bool))`，bool 为 full（溢出/丢事件）。
- `.gitignore`/`.git` 映射到父目录、`/.git/info/exclude` 与 `/.git/index` 映射到仓库根：**仅 expand_git_markers=true（代码 watcher）**执行；文档 watcher 不映射（上游作者要求）。
- helper 方法名冻结：`run_with_paths(launch, Option<&[PathBuf]>)`、`sync_code_with_paths` 同理；无路径或 full 发裸 `sync`/`sync code`；有路径发 `sync {JSON}` / `sync code {JSON}`；**空数组绝不发 `sync []`**（Swift 语义是空操作）。
- 路径发送前反斜杠统一转正斜杠并去重；helper 未运行或 args 变化时走全量启动（新进程首轮全量），此时不补发路径命令。

## 5. 托盘与面板

- 单击语义冻结：左键 Up 且 `tray_click != "window"` → toggle 面板（带托盘 rect）；`== "window"` → 开主窗口。存量 `tray_click=""` 一次性迁移为面板行为（发布说明要写）。`settings_info` 回显与 `set_tray_click` 存储按此改，不发明第三个值。
- 托盘矩形来自 `TrayIconEvent::Click` 的 rect（归一化为物理 Rect 后进 `panel_layout::frame` 与缓存）；缓存校验落在某屏内才用。
- `panel_layout` 接口冻结：`Rect{x,y,w,h:i32}`、`frame(work,full,tray,scale,height_log) -> (Rect,(f64,f64))`。
- `panel-shown` payload：`{originX, originY, reduceMotion}`（0..1 分数，前端自己钳制；系统减动效每次显示现查）。
- 高度动画落点：Rust `panel_height` 命令按 placement 逐帧重算位置（200ms 三次缓出，8ms 步进）；无 placement 或减动效时瞬时 `set_size`。面板前端只做弹簧 scale/opacity，不逐帧调 `panel_height`。
- 单色图标：程序化掩码（StatusMenu.swift 坐标为准，超采样覆盖率），墨色随任务栏浅/深主题；进度 2% 步进（50 档）从顶部顺时针扫；暂停双竖条；更新点保留红色实心+挖空圈。
- tooltip 随状态行更新：`DigUp — {line}`。

## 6. CLI / search-service 合同（#178 + #189）

- CLI 子命令与参数以 `Sources/digup/main.swift` 现行实现为准（`--all/--keyword/--text/--strong/--in/--here`、`show`、`status --json`）；排序保持本地已修版：score 降序、keywordRank 升序、稳定排序（同分 main 在 code 前），禁止回退到按 segmentID 打破平局。
- `segment_ref` 冻结格式：`"main:<id>"` / `"code:<id>"`（大小写敏感）；CLI 与 search-service 的 hits 都要带；text op 接受 `segment_ref` 参数并与旧 `segment+code` 并存。
- 裸数字 `show` 双库同号无 `--code/--all` 时报错消歧（退出码 1、stdout 空）。
- Windows 路径合同：`isAbsolutePath/gitDirPath/upperDrive/samePath/matches` 按 #189 语义（盘符绝对路径、UNC、大小写不敏感匹配）；`worktreeMainPath` 用 gitDirPath 解析，URL.path 实际分隔符为未验证项，实测前不许在代码里假设。

## 7. 活动页与设置页

- 窗口 label `"activity"`，命令名 `open_activity`；页面 `shell/ui/activity.html|js|css`，初始 `app_state` + 监听 `state`。
- 四计数口径对齐 Mac ActivityWindow：Waiting=pending+code.pending、Partial=unfinished、Completed=max(0,searchable-unfinished)+code.searchable、Failed=failed+code.failed；字段缺失时降级显示并标注，不编造数字。
- 设置页 omissions 两级展开：原因 → 扩展名桶（按 count 倒序，最多 5 桶 + Show all），示例路径点按调 `reveal`；无 omissions 时回退原 reasonLines。
- 设置：新装默认关自动更新检查（finish_setup 首启置 `update_checks_off=true`，存量设置不动）。

## 8. 版本与 git

- Windows 版本 0.7.0-beta.4（`tauri.conf.json`，已提交 dbfd1da）：高于已装官方 beta.3，避免被上游 feed 当降级覆盖；更新端点/pubkey 本轮不改（无自有签名密钥）。
- 子智能体**不 commit、不 merge、不 rebase**；主指挥按文件逐个提交，每提交一个可验证单元，提交信息用仓库现行整句祈使风格。任何文件在验证后被改，旧验证结论作废必须重验。
- 构建前置顺序：`fetch-vendor.sh` → `build-llama.sh` → `package-windows.sh`（ffmpeg 先跑 MSYS2 的 `build-ffmpeg.sh`）；合成验证必须隔离 `--index`/`DIGUP_MODELS`/`--settings`，禁止裸跑默认库。
