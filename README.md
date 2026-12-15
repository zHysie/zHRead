# zHRead

**版本 1.0.1**

zHRead 是 Windows 上的透明悬浮 TXT 阅读器，也可以编辑本地 Markdown 文件。按住右 Ctrl 显示窗口，松开即隐藏。阅读长篇 TXT 时，程序分段显示正文，并记住每个文件的阅读位置。

![zHRead 悬浮在 VS Code 上显示半透明的 TXT 正文](https://raw.githubusercontent.com/zHysie/zHRead/v1.0.1/docs/reading-example.png)

## 启动

1. 在 Windows 10 或 11 上，从 [GitHub Releases](https://github.com/zHysie/zHRead/releases/latest) 下载并解压 Windows 便携 ZIP。把 `启动-zHRead.vbs` 和 `zHRead.ps1` 放在同一目录。
2. 双击 `启动-zHRead.vbs`。按住右 Ctrl，点击出现的 `zH` 展开窗口。
3. 在窗口中按 `Ctrl+O`，或右键选择「打开文件（Markdown / TXT）」。TXT 以只读方式打开，Markdown 可编辑、保存和另存为。

程序使用 Windows PowerShell 5.1 和 WPF。需要用鼠标上侧键代替右 Ctrl 时，先安装 AutoHotkey v2，再运行 `鼠标上侧键右ctrl.ahk`。

## 阅读 TXT

- 在右键菜单勾选「按住阅读（右 Ctrl）」后，按住右 Ctrl 会直接展开 TXT 正文，可以用滚轮翻阅。
- 打开 TXT 或按 `Ctrl+Home` 时会跳过文件开头的空白行。正文缩进和段落空行保留，`Ctrl+End` 可跳到结尾。
- 在阅读窗口按 `Ctrl+G`，可按百分比、章节标题或关键词跳转。
- 再次打开同一个 TXT 时会恢复阅读位置。程序可识别带 BOM 的文本、UTF-8 和常见的 GBK／GB18030 小说文件。

## 快捷操作

| 操作 | 功能 |
| --- | --- |
| `Ctrl+S` | 保存 Markdown |
| `Ctrl+Shift+S` | Markdown 另存为 |
| `Alt` + 鼠标左键拖动 | 移动悬浮窗口 |
| `Alt` + 鼠标右键拖动 | 调整窗口宽高 |
| `Alt` + 滚轮 | 调整文字透明度 |
| `Ctrl+Shift+Q` | 保存 Markdown 并退出，或退出 TXT 阅读 |

## 本地数据

`zHRead.config.json` 会保存在脚本目录，记录最近打开的文件、窗口尺寸、透明度和 TXT 阅读进度。升级时可把旧的 `zHWriter.config.json` 放在同一目录，程序会在新配置尚未生成时读取它。未选择 Markdown 文件时，默认笔记路径为同目录的 `zH-notes.md`。

从旧版 zHRead 升级时，先退出程序，再把新 ZIP 解压到原目录并覆盖同名程序文件。保留原目录的 `zHRead.config.json`，即可继续使用已有的阅读进度和设置。
