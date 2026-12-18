# 自定义版维护

此分支保留 DigUp 的索引和搜索逻辑，菜单栏使用系统着色的单色图标。新安装默认关闭自动更新检查，已有设置由 Sparkle 保留。可在设置中手动调整。

## 界面与活动

菜单栏图标显示进度、暂停和更新状态。Index Activity 可以从菜单栏图标菜单、应用菜单和 Settings 的 Folders 页中打开。Folders 页的按钮名为 View Activity。

活动窗口显示当前读取与处理阶段、本轮进度、等待原因，以及暂停和恢复操作。最近文件列表只保留本次运行中最多 50 条变化记录。排队记录来自同步结果的有限样本，检测到变化不代表文件已排队。

文件夹详情按原因和扩展名显示遗漏计数，每组最多保留三个路径示例。跳过的目录按目录计数，不扫描其内容。

## 编译

在仓库根目录运行 `./build.sh`。需要 macOS、Swift 命令行工具和 Git。首次编译 llama.cpp 时需要网络，缺少 CMake 时脚本用 uv 建立本地环境。产物为 `build.noindex/DigUp.app`。没有 actool 时脚本优先复用已安装 DigUp 的 Assets.car，找不到时使用仓库内的 icns。

仅安装命令行工具且存在 macOS 26.5 SDK 时，脚本默认选择该 SDK，避开 macOS 27 SDK 的 SwiftUI 宏插件缺失问题。已有 `SDKROOT` 时保留用户指定值。测试可运行 `SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test -c release`。

本机已使用 macOS 26.5 SDK 编译应用并通过代码签名验证。Release 测试中 DigUpKit 的 15 个测试组、116 项测试全部通过，LlamaRuntime 的 2 个测试组、7 项测试也全部通过。参考向量测试使用本机已有模型实际执行。签名为本地 ad-hoc 签名。

## 合并上游

仓库的 `origin` 为 xizhui-cj/DigUp，`upstream` 为 ARahim3/DigUp。自定义分支为 `custom/monochrome-menubar`。

先提交本地修改，再运行 `./scripts/custom-update.sh`。脚本获取 upstream 标签，选择包含 macOS 应用配置的最新正式版本，合并并编译。也可传入明确的标签，例如 `./scripts/custom-update.sh v0.6.2`。有冲突时解决冲突并提交，再执行编译。检查变更和测试后自行推送。

## 安装与回滚

先退出正在运行的 DigUp。将旧版备份保存在仓库的 `.dev/backups` 下，避免在 Applications 中留下多个同标识的应用。索引、模型和设置存储在应用之外，替换应用前请单独备份数据。

在仓库根目录执行以下命令，将当前应用移入新建备份目录，再复制构建产物。请记下输出的备份目录路径。

```sh
mkdir -p .dev/backups
backup_dir="$(mktemp -d "$PWD/.dev/backups/before-install-XXXXXX")"
sudo mv /Applications/DigUp.app "$backup_dir/DigUp.app"
sudo ditto build.noindex/DigUp.app /Applications/DigUp.app
echo "$backup_dir"
```

回滚前退出自定义版。将下面的路径替换为安装时输出的备份目录，再执行命令。自定义版会保留在另一个备份目录。

```sh
backup_dir="/填写安装时输出的备份目录"
custom_backup="$(mktemp -d "$PWD/.dev/backups/custom-XXXXXX")"
sudo mv /Applications/DigUp.app "$custom_backup/DigUp.app"
sudo ditto "$backup_dir/DigUp.app" /Applications/DigUp.app
```

本地 ad-hoc 签名的应用可能再次询问文件夹权限。代码回滚可在单独分支上检查所需提交，再运行编译脚本。
