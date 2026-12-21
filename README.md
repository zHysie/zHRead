# zHRead

**版本 1.2.0**

zHRead 是 Windows 上的透明悬浮 TXT 和 EPUB 阅读器，也可以编辑本地 Markdown 文件。按住右 Ctrl 显示窗口，松开即隐藏。阅读长篇小说时，程序分段显示正文，并记住每个文件的阅读位置。

![zHRead 悬浮阅读示例](https://raw.githubusercontent.com/zHysie/zHRead/v1.2.0/docs/reading-example.png)

## 启动

1. 在 Windows 10 或 11 上，从 [GitHub Releases](https://github.com/zHysie/zHRead/releases/latest) 下载并解压 Windows 便携 ZIP。把 `启动-zHRead.vbs` 和 `zHRead.ps1` 放在同一目录。
2. 双击 `启动-zHRead.vbs`。按住右 Ctrl，点击出现的 `zH` 展开窗口。
3. 在窗口中按 `Ctrl+O`，或右键选择「打开文件（Markdown / TXT / EPUB）」。TXT 和 EPUB 以只读方式打开，Markdown 可编辑、保存和另存为。

程序使用 Windows PowerShell 5.1 和 WPF。需要用鼠标上侧键代替右 Ctrl 时，先安装 AutoHotkey v2，再运行 `鼠标上侧键右ctrl.ahk`。

## 阅读小说

- 在右键菜单勾选「按住阅读（右 Ctrl）」后，按住右 Ctrl 会直接展开小说正文，可以用滚轮翻阅。
- 打开 TXT 或按 `Ctrl+Home` 时会跳过文件开头的空白行。正文缩进和段落空行保留，`Ctrl+End` 可跳到结尾。
- 在阅读窗口按 `Ctrl+G`，可按百分比、章节标题或关键词跳转。
- 再次打开同一个 TXT 时会恢复阅读位置。程序可识别带 BOM 的文本、UTF-8 和常见的 GBK／GB18030 小说文件。

- EPUB 可直接打开。正文按全书阅读顺序连续滚动，读到章末继续向下滑即可。
- 阅读 EPUB 时，右键选择「EPUB 章节」，可以打开目录、跳到上一章或下一章。重新打开同一本书会恢复阅读位置。
- EPUB 以纯文字方式显示，保留章节和段落。
- 已在 Readest 下载的 EPUB，可从右键菜单「Readest 本地书库」直接选书。每次打开书库时都会重新读取本地列表。zHRead 会读取 Readest 的书库设置，也会查找正在运行的便携版。移动后可以先打开 Readest，让 zHRead 找到新位置。还可从「选择 Readest 书库位置」指定程序文件夹或包含 `library.json` 的 `Books` 文件夹，zHRead 会记住该位置。
- 从「Readest 本地书库」打开 EPUB 时，可以接着 Readest 上次读到的段落。两边都保存过进度时，选择从 zHRead 或 Readest 继续。zHRead 只读取 Readest 已保存到本机的进度。
- 启动 zHRead 时会检查上次那本 Readest EPUB 的本机进度。两边位置不同时可以选择续读位置，关闭选择窗口会沿用 zHRead 进度。
- zHRead 已在运行时，按住右 Ctrl 唤出当前 EPUB 也会检查本机 Readest。若 Readest 的位置有变化，会提示选择续读位置。
- 要继续读取其他设备的进度，请先手动打开 Readest，将那本书的进度同步到本机。

## 快捷操作

| 操作 | 功能 |
| --- | --- |
| `Ctrl+S` | 保存 Markdown |
| `Ctrl+Shift+S` | Markdown 另存为 |
| `Alt` + 鼠标左键拖动 | 移动悬浮窗口并记住位置 |
| `Alt` + 鼠标右键拖动 | 调整窗口宽高 |
| `Alt` + 滚轮 | 调整文字透明度 |
| `Ctrl+Shift+Q` | 保存 Markdown 并退出，或退出小说阅读 |

## 本地数据

`zHRead.config.json` 会保存在脚本目录，记录最近打开的文件、窗口位置和尺寸、透明度以及小说阅读进度。下次启动时会恢复悬浮窗口的位置。升级时可把旧的 `zHWriter.config.json` 放在同一目录，程序会在新配置尚未生成时读取它。未选择 Markdown 文件时，默认笔记路径为同目录的 `zH-notes.md`。

从旧版 zHRead 升级时，先退出程序，再把新 ZIP 解压到原目录并覆盖同名程序文件。保留原目录的 `zHRead.config.json`，即可继续使用已有的阅读进度和设置。
