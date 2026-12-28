# Portal 菜单栏搜索试用

从本机定制版 0.6.3 的 ac0726a 建立。只改 Mac 搜索入口与窗口布局，继续使用现有的搜索、列表、预览和键盘处理。

左键按下或按已绑定的快捷键立即切换搜索，第二次按下收起。右键、触控板双指轻点或 Control 点按显示原菜单。面板宽 780 点，空白高度 56 点，结果高度 480 点。面板以顶部中心为支点，从 6% 等比放大并渐显，收起时沿原路缩回。弹簧、透明度和逐帧驱动改编自 [Portal 7.2.0 的菜单栏示例](https://github.com/Aeastr/Portal/tree/7.2.0/Experimental/MenuBar)，由 AppKit 承载搜索和玻璃背景。输入框固定在顶端，结果和预览按展开后的高度排版，窗口下缘逐步揭开内容，外层统一裁切圆角。系统开启减弱动态效果时跳过弹簧。放大镜留在搜索框内。macOS 15 起用 Portal 的 StatusItemSelection 标出搜索开启状态，macOS 14 用原生按钮。

## 独立运行

在这个工作目录下执行以下命令。构建完成后也可以双击根目录的「试用菜单栏搜索.command」。

```sh
BUNDLE_ID=com.abdurrahim.DigUp.PortalPreview ./build.sh
./scripts/portal-preview.sh
```

试用脚本用独立设置、模型副本和五份示例笔记。可搜 violetstone 或寻梦。正式版运行时，试用快捷键为 ⌥⇧⌘空格，正式版继续使用 ⇧⌘空格。正式版已退出时重新启动试用版，试用版使用 ⇧⌘空格。用试用图标的原菜单退出。请用脚本启动以传入隔离参数。

## 验证

```sh
swiftc Sources/DigUpApp/MenuPanelLayout.swift Sources/DigUpApp/MenuSpring.swift Tests/MenuPanelLayout/main.swift -o .dev/layout
.dev/layout
PORTAL_PROBE=YES ./scripts/portal-preview.sh
```

先退出已运行的试用实例。检查输出目录内的 index.noindex/app.log，打开时 midX 和 top 应保持不变，宽高同步增长。检查输入及清空时 fieldY 的最小值与最大值是否一致。单击应显示面板，第二次点击和快速连按两次都应回到关闭状态。右键应显示原菜单。探针直接向处理函数传递 AppKit 事件，不测试物理点击命中。demo-results.png 记录最终面板。
