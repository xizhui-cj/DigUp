# Portal 菜单栏搜索试用

从本机定制版 0.6.3 的 ac0726a 建立。只改 Mac 搜索入口与窗口布局，继续使用现有的搜索、列表、预览和键盘处理。

单击图标或按已绑定的快捷键打开搜索。双击、右击或按住 Control 点击显示原菜单。为了避免双击时闪出搜索框，单击等待系统双击间隔，键盘打开不等待。面板默认宽 780 点，空白高度 56 点，结果高度 480 点。顶部固定，靠近屏幕边缘时向内移。macOS 15 起使用 Portal 7.2.0 跨窗口过渡，macOS 14 保留原生图标。

## 独立运行

在这个工作目录下执行以下命令。构建完成后也可以双击根目录的「试用菜单栏搜索.command」。

```sh
BUNDLE_ID=com.abdurrahim.DigUp.PortalPreview ./build.sh
./scripts/portal-preview.sh
```

试用脚本用独立设置、模型副本和五份示例笔记。可搜 violetstone 或寻梦。正式版运行时，试用快捷键为 ⌥⇧⌘空格，正式版继续使用 ⇧⌘空格。正式版已退出时重新启动试用版，试用版使用 ⇧⌘空格。用试用图标的原菜单退出。请用脚本启动以传入隔离参数。

## 验证

```sh
swiftc Sources/DigUpApp/MenuPanelLayout.swift Tests/MenuPanelLayout/main.swift -o .dev/layout
.dev/layout
PORTAL_PROBE=YES ./scripts/portal-preview.sh
```

先退出已运行的试用实例。检查输出目录内的 index.noindex/app.log，单击应显示面板，双击应显示菜单且搜索框不出现。探针直接向处理函数传递 AppKit 事件，不测试物理点击命中。demo-results.png 记录最终面板。
