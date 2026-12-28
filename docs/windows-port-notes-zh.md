# Windows 移植开工前审计事实（C1）

> 基线：分支 `port/windows-tray-panel`，HEAD `dbfd1da`（Bump the Windows build to 0.7.0-beta.4）。
> shell 证据以 `git grep HEAD` / `git show HEAD:` 的行号为准；`Sources/` 与 `Sources/digup/` 不在审计时的工作区改动列表中，以文件行号为准。
> 审计时工作区另有未提交改动（`shell/src-tauri/src/{helper,status,watcher}.rs`、`shell/ui/{panel,settings}.{js,css,html}` 等，属另一路在途工作），本文不以工作区行号下结论；凡只在工作区出现的实现，均标注「待主会话复核」。

**开头统一声明的未定/未核项**（第 6 节规则 8）：

1. Mac 媒体提取器内部实现（`Platform/Apple/Media+Apple.swift`）本轮未亲手读，第 1 章只写两端分类判定与 Portable 侧提取器实况。
2. 托盘「更新点」红色绘制的代码行号未找到（见 5.3）。
3. 官方 beta.3 的发布内容未做外部核对，第 4 章只写本地 HEAD 实际有无，不引用外部说法。
4. 代码索引的 git 调用在 Windows 上的环境变量行为未实测（见 2.2 注）。
5. 工作区在途改动（含疑似 Scanning 状态实现）未计入任何结论，合入后需按第 6 节规则 5 重验。

---

## 1. 文件格式对照

分类分两路：普通索引走 `Rules.classify`（Mac 用 UTType，Portable 用扩展名集合），代码索引走共享的 `Rules.classifyCode`（`Sources/DigUpKit/Rules.swift:75-92`，两端共用同一函数）。下表按扩展名分组；Mac 判定 = `Sources/DigUpKit/Platform/Apple/Files+Apple.swift:10-32`，Windows 判定 = `Sources/DigUpKit/Platform/Portable/Files+Portable.swift:26-46`，除非行内另注集合定义行。

| 扩展名组 | Mac 判定 | Windows Portable 判定 | 提取器（Mac / Windows） | 证据（文件:行号） |
|---|---|---|---|---|
| txt/text/md/markdown/typ/html/htm | `.doc` | `.doc`（同一集合先判） | 共用 `DocExtractor.text`：html 去标签、其余直读 | `Rules.swift:24-26`（docExtensions 定义） |
| docx/odt/rtf | `.doc` | `.doc` | Mac Cocoa 文本系统 / Win 解 zip 内 XML（docx、odt）、RTF 剥控制词 | `Docs+Portable.swift:10-17`；Mac 侧 `Extractors+Apple.swift:199-207` |
| doc（老 Word） | `.doc` | `.doc`（分类照收） | Mac 可读（`.docFormat`）/ Win **不可读**，抛 unreadable 明确报错 | `Docs+Portable.swift:18-19` |
| xlsx/pptx/ods/odp | `.doc` | `.doc` | 两端共用 `OfficeText`（解 zip 内 XML）；老二进制 .xls/.ppt 不在任何集合、不收 | `OfficeText.swift:12-24` |
| pdf | `.pdf`（UTType pdf） | `.pdf`（扩展名） | Mac PDFKit / Win PDFium（取文本 + 页面渲染成图） | `PDF+Portable.swift:87-116`；Mac 侧 `Extractors+Apple.swift:118-165` |
| jpg/png/gif/bmp/psd/tga/pnm 等位图 | `.image`（UTType image，截图名改判 `.screenshot`） | `.image`（扩展名集合，含 `jfif/pgm/ppm`） | Mac ImageIO / Win stb_image 直读 | `Files+Portable.swift:14-17`（imageExtensions 定义）；Win 解码 `Images+Portable.swift:19-23` |
| heic/heif/webp/tif/tiff/avif | `.image` | `.image`（集合内） | Mac ImageIO 直读 / Win 走 ffmpeg（无 ffmpeg 报错；平铺 TIFF 明确不读） | `Images+Portable.swift:49-64`、`Images+Portable.swift:26-28` |
| RAW：cr2/nef/arw/dng/raf/orf/rw2 | `.image`（UTType image） | `.image`（集合内，与位图同列） | Mac ImageIO 可读 / Win **明确失败**并写明原因（`notReadYet`） | `Images+Portable.swift:67-70`（抛错点在 `:25`） |
| svg | `.image`（UTType image 符合） | **不收**（不在 imageExtensions 内，落 `.ignore`） | Mac AppKit 绘制矢量图 / Win 无绘制器（`drawsVectorPictures=false`） | `Images+Portable.swift:8-9`；Mac 侧 `Extractors+Apple.swift:16`、`:41-65` |
| 截图命名图（Screenshot*/Screen Shot*/CleanShot*/SCR-* 或 Screenshots 文件夹） | `.screenshot`（xattr 标记优先） | `.screenshot`（仅名+文件夹，`hasScreenshotMarker=false`） | 图片向量两端都有；截图 OCR 仅 Mac 有，Win 恒空串 | `Rules.swift:127-134`；Win OCR `Images+Portable.swift:73-78`；Mac OCR `Extractors+Apple.swift:84-97` |
| mp3/m4a/aac/wav/flac/ogg/opus 等音频 | `.audio`（UTType audio） | `.audio`（扩展名集合） | Mac AVFoundation（本轮未核内部）/ Win ffmpeg 解 16kHz 单声道窗口 | `Files+Portable.swift:18-20`；Win `Media+Portable.swift:82-122` |
| mp4/mov/mkv/webm/avi/wmv 等视频 | `.video`（UTType movie） | `.video`（扩展名集合） | Mac AVFoundation（本轮未核）/ Win ffmpeg 抽关键帧（8×8 平均哈希去重） | `Files+Portable.swift:21-23`；Win `Media+Portable.swift:128-167` |
| ts/mts/m2ts | 先嗅探：真 MPEG-TS→`.video`，否则按代码处理（默认 skip）；云占位先 skip | 与左完全相同（含 dataless 先判） | — | `Files+Apple.swift:15-20`；`Files+Portable.swift:31-36` |
| m4p（FairPlay 保护音乐） | `.skip("copy-protected")` | 同左 | 不读 | `Rules.swift:30` |
| 代码/数据扩展（py/js/json/csv/log 等） | `.skip("code or data file")`，开 includeCode 时作 `.doc`；另有 UTType source/script 一路 | `.skip("code or data file")`，开 includeCode 时作 `.doc`（code∪source 集合） | 代码索引走 `classifyCode` 另一路（见章首） | `Rules.swift:33-40`（codeExtensions）；Win `Files+Portable.swift:38-40` |
| 其余一切 | `.ignore` | `.ignore` | — | `Files+Portable.swift:45-46` |

**故意差异（照实写）**：SVG 不收（分类层就排除，不是提取失败）；`.doc` 只标记 `.doc` 但 Win 读不了、Mac 能读；RAW 收进 `.image` 但 Win 解码失败、留说明；截图 Win 无 OCR（图片向量+文件名代替）。PDF 另有一处：文本层丢字（`lostLetters`）时 Mac 用 OCR 替换、Win 保持原样（`PDF+Portable.swift:1-2` 头注与 `:100-108` 分支）。

**结论**：本轮不补这些平台缺口——理由是不在移植说明五项范围内，且补法都要新接渲染器/OCR（SVG 绘制、RAW 解码、截图 OCR、老 .doc 解析），与五项移植（高度动画、gitignore 展开、更新点、版本号、更新检查默认值）无依赖关系，不应混入同一可验证单元。

## 2. 过滤规则清单

普通索引与代码索引在 `Crawler.crawl` 分流（`Sources/DigUpKit/Crawler.swift:164-165`）。每行一个规则：「Windows 生效情况」三档——共享生效（同代码路径在 Win 照走）/ 需接线（机制在 helper 侧在、shell 侧未发）/ 平台缺口。

| 规则 | 位置 | 做什么 | Windows 生效情况 |
|---|---|---|---|
| 隐藏文件/文件夹 | `Crawler.swift:111-113`（祖先链查点开头与 isHidden）；Win 走查 `Files+Portable.swift:216`（点开头或 `FILE_ATTRIBUTE_HIDDEN`） | 不走、不收（Mac 枚举器 `.skipsHiddenFiles` 在 `Crawler.swift:130-132`） | 共享生效 |
| .gitignore（仅代码索引） | `Crawler.swift:189-192` 仅 `options.code` 时查；清单来自 `GitFiles.list` 跑 `git ls-files --exclude-standard`（`Crawler.swift:315-316`） | 被 git 忽略的文件不进代码索引；普通索引不认此规则 | 共享生效（代码路）；注：进程环境里 PATH 写死 `/usr/bin:/bin`（`Crawler.swift:319`），git 路径本身由 `FileSystem.git` 在 Win 用分号分隔 PATH 解析（`Files+Portable.swift:144`、`:156-170`），环境行为未实测，见未核项 4 |
| 项目标记 | `Rules.swift:18-22`（.git/package.json/Cargo.toml 等 15 项 + xcodeproj/xcworkspace）；判定 `Rules.swift:174-181` | 普通索引中，项目文件夹内只保留截图，其余标 `inside a code project` 不入索引（`Crawler.swift:221-222`） | 共享生效 |
| .noindex 文件夹 | `Rules.swift:157`（`skipReason` 后缀判定；文件夹级跳过在 `Crawler.swift:146-151`） | 整夹不走并计数 | 共享生效 |
| CACHEDIR.TAG | `Rules.swift:165-172`（须 43 字节签名头逐字命中 `Rules.swift:170`）；根目录命中在 `Crawler.swift:96-99` | 缓存文件夹整夹跳过 | 共享生效（亲手核：签名常量与长度注释一致） |
| 开发者目录 | `Rules.swift:13-15`（node_modules/bower_components/venv/site-packages/__pycache__/DerivedData/Pods/Carthage；`skipReason` 在 `Rules.swift:156`）；代码路另有 `Rules.swift:67-71` 的 vendored/built 名单 | 普通跳过整夹；代码路额外跳过 vendor/build/dist/target 等 | 共享生效（shell watcher 有同名单复制：`watcher.rs:14` HEAD） |
| 数据集 | `Rules.swift:195-209`（同夹同类 ≥300 且 ≥70% 机器命名（`:203-205`），自选根目录豁免 `:198`）；调用在 `Crawler.swift:228-242`（仅非代码且未开 includeDatasets） | 整夹标 dataset 跳过并计数 | 共享生效 |
| 密钥文件 | `Rules.swift:95-102`（pem/key/p12/… 扩展名 `:97-98`；id_rsa/.env/secret/credential… 前缀 `:100-101`）；唯一调用点 `Rules.swift:79` 在 `classifyCode` 内 | 代码索引中标 `key or password file` 跳过。**普通索引没有此门**：两端 `classify` 都不调用 `isSecret`，靠扩展名不在集合而 ignore（如 .pem）；名为 secret 的 .txt 在普通路仍会进 `.doc`——两端同此行为，非 Win 特有缺口 | 共享生效（仅代码路）；普通路规则本身有限，两端一致 |
| 云占位 | `Crawler.swift:176-180`（分类为可索引后、读内容前查 dataless 则 skip）；ts 特例 `Files+Portable.swift:33` | 不下载占位文件，标 `in the cloud, not downloaded` | 共享生效；Win 的 dataless 定义在 `Files+Portable.swift:84`（`RECALL_ON_DATA_ACCESS|RECALL_ON_OPEN|OFFLINE` 位），查属性不打开文件 |

**待主会话复核**（本章未亲手逐行核 shell watcher 的 `walked` 判定与引擎 `Rules.isWalked` 的对应关系）：shell 侧 watcher 用自有判定决定是否发 sync，其与上表规则的逐项对应未在本轮核对。

## 3. CLI 兼容审计表

shell 实际调用面（全部亲手 grep/读）：面板白名单 `shell/src-tauri/src/main.rs:262`（HEAD）只放行 `search/embed_ahead/text/render/prewarm/status/summaries` 七项；白名单外的内部直调有 `folders`（`main.rs:867-871` HEAD）、`reload`、`quit`（`helper.rs:207` HEAD）。进程启动参数：search-service 在 `main.rs:696-699`、index-service 在 `main.rs:192-199`（含 `--backfill`、必要时 `--prune`），共享参数拼装在 `main.rs:239-254`（`--exclude/--exclude-ext/--code-root/--code-exclude`）。helper 侧入口：`Sources/digup/main.swift:686-724`（index-service）、`SearchService.swift:391-402`（search-service）。

图例：✓ 支持 / 半（能用但缺字段或缺路径）/ 缺。

| shell 调用面 | 位置（shell 侧 HEAD） | Sources/digup 支持 | 判定 | 证据（文件:行号） |
|---|---|---|---|---|
| search-service `search` | `main.rs:262` 白名单；UI 发 `meaning/prefix_last/limit` | op 在 `SearchService.swift:126-170` 全实现，hits 走 `hitFields` | **半**：hits 有 `segment_id`（`SearchService.swift:365-367`），缺 `segment_ref`——CLI `search --json` 有（`main.swift:504`），service 层没有。shell UI 目前只用 `segment_id` 预览（`shell/ui/panel.js:336` HEAD），暂不炸，但 `show` 回读合同在 service 面断裂 | `SearchService.swift:364-378` |
| `embed_ahead` | 白名单内 | ✓ | ✓ | `SearchService.swift:171-173` |
| `text` | 白名单内（`segment`+`code`） | ✓（segment 须为 NSNumber，否则报错） | ✓ | `SearchService.swift:174-177` |
| `render` | 白名单内；异步线程回复（不阻塞打字） | ✓ 两槽信号量限流 | ✓ | `SearchService.swift:99-112`、`:266-281` |
| `prewarm` | 白名单内 | ✓（起编码器+载向量） | ✓ | `SearchService.swift:203-207` |
| `status` | 白名单内；启动预热在 `main.rs:800`（HEAD）直调 | ✓（含 store 计数合并） | ✓ | `SearchService.swift:208-224` |
| `summaries` | 白名单内；settings 页用（`shell/ui/settings.js:152`、`353` HEAD） | ✓ | ✓ | `SearchService.swift:187-189`、`:235-262` |
| `folders` | 白名单**外**，仅内部 `folders_request` 直调 | ✓（无代码文件夹时关代码索引） | ✓（内部面） | `SearchService.swift:190-202` |
| `reload` | 白名单外，内部直调 | ✓ | ✓ | `SearchService.swift:178-186` |
| `quit` | `helper.rs:207` HEAD（stop 时发） | ✓ 回 ok 后退出 | ✓ | `SearchService.swift:94-98` |
| index-service 裸 `sync` 行 | `helper.rs:240` HEAD（`IndexService::run` 写裸行） | ✓ 裸行=全量同步（`IndexService.swift:352`） | **半**：兼容全量，但 watcher 丢路径（见下行），scoped 同步未接 | `shell/src-tauri/src/watcher.rs:36` HEAD（`sender.send(())` 只发单位信号，paths 仅用于 `walked` 过滤） |
| index-service `sync code` 行 | `helper.rs:281` HEAD | ✓ 裸行=代码全量（`IndexService.swift:359`）；带 JSON 路径的 scoped 行亦已实现（`:360-365`，主索引 `:353-358`） | **半**：同上，shell 从不发 JSON 路径 | `IndexService.swift:348-379`（readCommands 全协议） |
| index-service 启动参数 `--backfill/--prune/--code-root/--code-exclude/--exclude/--exclude-ext/--index` | `main.rs:192-199`、`:239-254` HEAD | ✓ 全部有消费点；`--prune`→`keepOnly` 在 `main.swift:701-703` | ✓ | `main.swift:705-722` |
| index-service `stop`/`backfill on\|off` 行 | `helper.rs:288-292` HEAD 发 `stop` | ✓ | ✓（`backfill on/off` shell 侧未找到发送点，记未找到） | `IndexService.swift:367-372` |
| `download-model [--to]` | `main.rs:157-163`（HEAD） | ✓ 事件面 `file/progress/waiting/verifying/retry/done/error` 全在 | ✓ | `DownloadModel.swift:9-15`、`:16-67` |
| `estimate --json [--code]` | `main.rs:271-280`（HEAD） | ✓ 一行一文件夹，含 `left_out`（`:309`）、`datasets`、`subfolders` | ✓ | `main.swift:291-311` |
| `speed --model --if-needed --when-quiet 60 --json` | shell 启动后调用（`main.rs` HEAD，行号以 HEAD grep 为准） | ✓ `--model` 路径完备（测速/比对 CPU-GPU/落盘）；但 **Portable 无 Metal 测速桩**：`Speed+Portable.swift:6-7` 的 `measure()` 返回 nil，裸 `digup speed` 只打印「no speed check here」（`main.swift:737`） | **半**（`--model` ✓，裸 speed 在 Win 无检测） | `Speed+Portable.swift:5-11` 放 `main.swift:728-745` |

**已知缺口（两条，任务指定）**：
1. service hits 缺 `segment_ref`（`SearchService.swift:364-378` 对照 `main.swift:504`）。
2. watcher 只发裸 sync：shell watcher 把变更路径只用于过滤、信号是单位值（`watcher.rs:36` HEAD），`run/sync_code` 只写裸行（`helper.rs:240`、`:281` HEAD），helper 侧 scoped JSON 路径协议（`IndexService.swift:353-365`）无人发送。后果：代码文件夹里 .gitignore 变化触发不了一次 scoped 代码同步（见 5.2）。

## 4. beta.3 差异备忘（以本地 HEAD grep 为准）

本章判定标准：`git grep HEAD` 在本地 HEAD `dbfd1da` 的实际有无。官方 beta.3 发布内容未核对，不引用外部说法；任务点名的四项逐项对账如下。

| 项 | 本地 HEAD 实况 | 本轮取舍 | 证据（文件:行号或 grep 结果） |
|---|---|---|---|
| Scanning 状态 | **未找到**：`git grep -n -E 'Scanning\|scanning' HEAD -- shell Sources` 零命中；helper 从不发出 `"scanning"` 事件（同 grep 查 `"scanning"` 事件零命中）；shell `Activity` 枚举无此变体（HEAD `status.rs` grep Scanning 零命中） | **需要**：若要对齐，本轮需 helper 发事件 + shell 加状态；仅改 shell 无事件可消费 | `git grep HEAD` 零命中（命令与范围在左列，可复跑证伪） |
| `left_out` 在设置页 | **已有主索引半边**：helper 同步事件带 `left_out`（`IndexService.swift:256`）；shell HEAD `status.rs:32-33`（注释、字段）、`:58`（sync 事件摄入）、`:203`（快照输出 `leftOut`）；设置页 HEAD `settings.js:228-230` 读主索引 `leftOut`，但 **代码文件夹在 `:229` 被强制取 `{}`**；`code_left_out` 在 HEAD 全仓 grep **未找到** | **需要**（半边补齐）：代码索引侧补 `code_left_out` 字段与设置页代码分支；主索引侧已 ✓ 不动 | `IndexService.swift:255-256` |
| prune 删文件夹 | **已完整存在**：shell 置位三处（删主文件夹 `main.rs:1325`、改代码文件夹 `main.rs:1370`、删代码文件夹 `main.rs:1402` HEAD），`--prune` 启动拼装在 `main.rs:193-195` HEAD，删最后一个文件夹仍起 helper 的条件在 `main.rs:893` 注释与 `:901-902`；helper 侧 `--prune`→`keepOnly`（`main.swift:701-703`）→`store.prune` 并发 `pruned` 事件（`IndexService.swift:97-100`） | 已具备，本轮**只回归验证**（真删一夹看索引文件数与 `pruned` 事件），不新写逻辑 | `IndexStore.swift:320`（`prune(keepingUnder:)` 实现，grep 定位） |
| idle 退出 | **helper 侧已有**：index-service 空闲后发 `idle` 并在 linger 到期后退出进程（`IndexService.swift:182` 发 counts、`:184` 退出条件、`:331-346` 的 `waitForWork` 以 linger 为界）；search-service 编码器空闲释放、双倍空闲进程自退并发 `exit/reason:idle`（`SearchService.swift:332-347`，退出点 `:338-341`）；shell 侧 HEAD `status.rs:72` 将 `idle\|waiting` 事件归 `Activity::Idle`，`main.rs:1852-1863` HEAD 在 idle/exit 时触发 reload | helper+状态归位均已 ✓；「进程退出后 shell 自动重启」在 HEAD 的证据链未在本轮亲手走通，记**待主会话复核**，不写成缺口定论 | `IndexService.swift:182-185` |
| macOS 专属（明确不取） | Vision OCR（`Extractors+Apple.swift:84-109`）、PDFKit/ImageIO/AppKit 矢量绘制（同文件 `:16`、`:41-65`）、Spotlight 页数/时长估算（`Files+Apple.swift:127-130`）、截图 xattr 标记（`Files+Apple.swift:66-68`）、Cocoa 富文本（`Extractors+Apple.swift:199-207`） | **明确不取**：均为 Apple 平台 API，Portable 侧以替代实现或明确缺口处理（见第 1 章），本轮不移植、不接线 | 上列各行均在 `#if canImport(...)` 平台守卫内 |

**待主会话复核**：审计中工作区出现过未提交的 Scanning 状态雏形（`status.rs` 工作区版含 `Scanning` 变体），行号随在途编辑漂移，未计入上表；主会话合入后须按第 6 节规则 5 对本章重跑 grep 再下结论。

## 5. 本轮范围与不做事项

五项移植边界如下。已冻结决定（按指挥指令直接写入，不再列为待定）三条：版本号、.gitignore 展开范围、更新检查新装默认。

| # | 项 | 边界与落点（事实） | 当前状态 | 证据（文件:行号或 hash） |
|---|---|---|---|---|
| 5.1 | 高度动画落点 | 面板高度只有三档（56/480/640，`panel.js:10-12` HEAD），切换点在 `render()`（`panel.js:174-178` HEAD）算出新高后调 `fit()`；`fit()` 两路：全屏窗时直写样式高（`panel.js:161` HEAD），普通窗则 `invoke("panel_height")` 请原生窗口改高（`panel.js:158` HEAD）。HEAD 的 `panel.css` 中 transition 只有 chevron 一处（`panel.css:236-237` HEAD），**高度过渡未找到**。事实边界：网页 CSS 高度动画只能落在全屏窗那一路（`panel.js:161` 的样式赋值点 + 面板元素的 CSS transition）；`panel_height` 原生改高路径动画跟不上，作为本轮不做。 | 落点已定位，未实现 | `panel.js:154-164` HEAD（`fit()` 全文注释与实现） |
| 5.2 | .gitignore 展开仅代码 watcher（**已决定**） | 展开仅限代码 watcher：代码文件夹内 `.gitignore`/`.git` 的变化触发代码索引重同步。Mac 侧已有此脚手架：监听到这两个名字时上报所在子树（`Sources/DigUpApp/FolderWatcher.swift:46-51`，grep 定位）；helper 侧 scoped 代码同步协议已备（`IndexService.swift:360-365`）。shell 侧现状：watcher 丢弃路径（`watcher.rs:36` HEAD）、只发裸 `sync code`（`helper.rs:281` HEAD） | 决定已冻结；shell 侧接线未做（属本轮五项内待实现的接线活） | `Crawler.swift:189-192`（gitignore 认定的最终裁判在代码爬取处） |
| 5.3 | 更新点保留红色（**已决定保留**） | 决定：更新提示点维持红色，不改样式、不去掉。本轮亲手核查范围内未找到红色点的绘制行号（`tray_icon.rs` 未读），实现细节记未找到，不填猜测 | 决定已冻结；现状即合规，无需改动 | 未找到（本轮未亲手核托盘图标绘制代码） |
| 5.4 | 版本号 0.7.0-beta.4（**已提交**） | `shell/src-tauri/tauri.conf.json:4`（HEAD）即 `"0.7.0-beta.4"`，提交 `dbfd1da` 在当前 HEAD | 已完成，不在本轮再动 | 提交 `dbfd1da`；`tauri.conf.json:4` |
| 5.5 | 更新检查新装默认关（**已决定**） | 决定：fresh install 默认不自动检查更新。现状与决定相反：HEAD `settings.rs:38-39` 注释明说默认开，`update_checks_off` 默认 false；日查门控在 `updates.rs:123` HEAD（`!settings.update_checks_off && 已过一天`）。落点即此二处（默认值 + 门控），存量用户已有 settings 文件字段值不受影响，只有新装走新默认 | 决定已冻结；代码未改（待实现） | `settings.rs:38-39`、`updates.rs:121-126`（HEAD） |

**不做事项**（本轮明确排除）：

- 不补第 1 章的平台提取器缺口（SVG 绘制、RAW 解码、截图 OCR、老 `.doc` 解析、PDF OCR 替换）——新接渲染器/OCR，不在五项内。
- 不做 `panel_height` 原生路径的高度动画（5.1 已述边界）。
- 不把 .gitignore 展开扩到主 watcher（5.2 已决定仅代码 watcher）。
- 不改更新点样式（5.3 保留红色）；不手动检查更新入口的行为不在本轮改动内。
- 不 commit/merge/rebase、不切分支（第 6 节规则 2）；本路只新建本文一份文档，提交由主会话统一执行。
- 第 3 章两条已知缺口（`segment_ref` 缺失、watcher 裸 sync）中，裸 sync 的 scoped 接线与 5.2 同路；`segment_ref` 是否本轮补，未在本路五项内，不擅自扩围，记为待主会话决定。

---

## 附：证据强度自评（本路审计自评，非独立验证）

- 第 1、2 章：判定代码两端亲读，行号来自当前文件；**最弱点**是密钥文件在普通路的论断（「无此门」为 absence 论断，由 `classify` 全文 `:10-32`/`:26-46` 无 `isSecret` 调用＋全仓 grep 仅 2 命中（`Rules.swift:79` 调用、`:95` 定义）支撑，已写明）。
- 第 3 章：白名单与调用面亲手 grep，helper 侧亲读；`backfill on/off` 发送点标未找到，因为只 grep 了 shell src 未见发送，不排除 UI 层。
- 第 4 章：**全篇最弱**——「beta.3 差集」的官方侧未经外部核对（按指令以本地 grep 为准），且 Scanning 项的结论依赖 HEAD 零命中这一条 grep；工作区在途实现合入后本章结论即须重验，故文中已给可复跑的命令口径。
- 第 5 章：5.3 一项证据为「未找到」，是全篇唯一零证据条目（决定本身来自指挥指令，非代码事实）；其余四项行号均亲手核到 HEAD。

---

## 6. 构建偏差记录（开工后实测）

> 日期与执行者口径：2026-12-28，主指挥实测口径（本路子智能体转录记录；构建过程未独立复测，在位文件已抽核）。

### 6.1 ffmpeg 未源码编译，改拷官方包内 exe
- 决定与原因：未按 `build-ffmpeg.sh` 源码编译，改用本机已装官方 DigUp（`D:\Digup\helper`）的 `ffmpeg.exe`/`ffprobe.exe`（上游同款小静态构建）拷入 `Vendor/ffmpeg/bin`；因 MSYS2 镜像经代理 TLS 断连反复失败。
- 影响：二进制来源与仓库脚本路径不一致、可复现性下降；许可证由官方 ffmpeg 9.0.2 / dav1d 1.5.2 源码包提取补齐，`ffmpeg-version.txt` 由该 exe 的 `-version` 输出生成，版本对应关系依赖人工拷贝而非构建脚本。
- 回退/补齐：恢复 MSYS2 后重跑 `build-ffmpeg.sh` 覆盖 `Vendor/ffmpeg`，即回到脚本构建产物。

### 6.2 llama 先 CPU-only、后 Vulkan 重编（第一段已 superseded）
- 第一段（已 superseded，保留历史结论）：先采用 CPU-only 变体，因当时本机无 Vulkan SDK / GPU 后端。保留口径：cargo/swift 测试与 40 条合成断言都是在 CPU 版 helper 上测的，结论绑定 CPU 版。
- 第二段（现行）：Vulkan SDK 1.4.363.0 已按 CI 配方安装（SHA256 校验全等，主指挥回报），删 `Vendor/llama` 的 BUILD 印章触发重编，现印章为 `b11461 … vulkan`（本路抽核在位），`ggml-vulkan.dll` 45,313,536 字节（主指挥回报）；安装包已重新打包（40,630,472 字节）并装到 `D:\Digup\DigUp.exe`（用户要求的浅位置，桌面快捷方式指向该路径；exe 在位已抽核）。GPU 冒烟（主指挥回报）：12 张合成图建库 4.16 秒，`worker.log` 含 `backends: Vulkan, CPU`。
- 影响/口径：CPU 段的全部测试结论不自动转移到 GPU 版，GPU 版只做了冒烟；全量回归须在 GPU 版 helper 上重跑后才算数，补齐办法即重跑该套测试。

### 6.3 版本号 0.7.0-beta.4 是本地发布线，非上游版本
- 决定与原因：Windows 构建版本号定为 `0.7.0-beta.4`，为高于本机已装官方 beta.3 而抬的发布线（合同第 8 节），不是上游版本号。
- 影响：升级比较以此本地线为准，读数时勿与上游版本号混为一谈。
- 回退/补齐：无需回退；若日后改为对齐上游版本口径，另开决定并同步更新检查的版本比较处。

### 6.4 工具链安装波折与网络结论
- 决定与原因：记录安装过程偏差——三个安装器并行导致互相抢带宽，VS 安装中途被误停后在缓存基础上重装成功，最终结果装好（主指挥口径：`cargo test` 33 项通过，本路未复跑）。
- 影响与结论：本机网络直连境外 CDN 基本不通（实测 7.8KB/s），后续一切下载必须走本机代理；安装类任务应串行执行，不再并行开多个安装器。
- 回退/补齐：无需回退；直连失败、TLS 断连等症状先查代理再查镜像本身。

### 6.5 pacman 配置改动（本机工具配置，非仓库改动）
- 决定与原因：MSYS2 的 `/etc/pacman.conf` 启用了带代理的 `XferCommand`（原文件已备份为 `pacman.conf.bak-digup`），因直连境外源基本不通，与 6.4 同源。
- 影响：只影响本机 MSYS2 的包管理行为，不属于仓库改动、不入版本控制；换机或重装 MSYS2 后需重做此配置。
- 回退/补齐：以 `pacman.conf.bak-digup` 覆盖 `/etc/pacman.conf` 即恢复原配置。

### 6.6 面板沉底修复（高度动画代际令牌差一）
- 根因与修复：面板沉底的根因是高度动画代际令牌差一（`be16977` 引入，动画线程首步即退出）；修复含落窗钳位兜底与一例单测，`cargo test` 34 项全过（主指挥回报），已真机截图验证底边钉住、向上展开，提交 `754bf61`（本路核：两提交均在 HEAD 祖先链上）。
- 同提交落地：`--encoder-idle 1800` 已随 `754bf61` 落地（`shell/src-tauri/src/main.rs:821` HEAD，本路核对在位），search-service 空闲释放编码器的时间由默认值改为 1800 秒。
- 影响口径：此前基于 CPU 版 helper 的面板验证结论（6.2 第一段）在沉底修复后需以真机截图口径为准，单测全过不替代真机手感验证。

### 6.7 线程数测量与 DIGUP_THREADS=16 的决定
- 测量（主指挥回报）：本机 i9-13980HX 上 `DIGUP_THREADS` 三档（8/12/16）`speed --model` 均值分别为 13.94 / 14.51 / 12.83（每档 2 次，样本小，不下定论）。
- 决定：主指挥定用户级 `DIGUP_THREADS=16`，重登录后对桌面启动的进程生效。
- 影响口径：GPU 路径下该变量只影响 CPU 侧准备与回退，不改变 GPU 推理本身；三档差在样本内不可判优劣，此决定是拍板值而非测量结论，回退办法是改用户级环境变量即时换档再测。

### 6.8 验证期 previews 缩略图减少的核对结论
- 现象与原因：验证期间真实索引 `previews\` 缩略图文件数减少，系程序自身缓存清理，非索引数据变动。
- 核对结论（主指挥回报）：装前装后对 `index.sqlite`、模型与设置做 diff 为空（9 文件清单核对），数据文件未被验证过程改动。
- 回退/补齐：无需补齐；重跑验证时继续以该 9 文件清单为前后对照。
