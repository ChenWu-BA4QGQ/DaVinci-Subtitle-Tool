# 达芬奇 Text+ 字幕导出插件

当前版本只导出当前时间线中的独立 Text+ 标题。普通“文本”片段不会进入表格，也不会修改项目。Excel 的第一个工作表叫“字幕”，列为 `ID / 轨道 / 入点 / 出点 / EN`。翻译社可自行添加语言列并填写完整表头，例如 `JP-日本`。未来的回填功能应直接读取用户所选表头单元格的完整内容，不限定语言代码格式。

## 安装一次

- Mac：双击 `install_mac.command`。如果系统不允许双击，可在 VS Code 终端运行 `zsh install_mac.command`。
- Windows：需先安装 Python 3，并在安装时勾选加入 PATH。随后在 PowerShell 中运行 `install_windows.ps1`。安装程序将脚本加入达芬奇菜单，并在登录时自动运行本地 Excel 生成程序。

安装后若达芬奇菜单尚未显示新脚本，重启达芬奇一次。打开目标时间线，点击 **工作区 → 脚本 → DaVinci Subtitle Export**。每次都会先弹出文件夹选择窗口；选好位置后才开始导出，取消选择则不导出。Excel 会保存到这次选择的文件夹，并自动打开该文件夹。

所选文件夹必须允许本地 Excel 生成程序写入。macOS 可能阻止后台程序写入外接磁盘；若保存失败，插件会打开错误说明，请重新导出并选择“文稿/Documents”中的文件夹。

## 导出规则

- 以视频轨号、准确帧数和 Resolve 片段 ID 区分片段；相同时间或相同文字均保留为独立行。
- 出点是标题最后显示帧；第二个“校验信息”工作表另存不含在显示范围内的结束边界帧。
- 一个 Text+ 内有多个文字节点、帧率不是整数、或文字内容无法安全解析时，停止该次生成，在插件数据目录 `failures` 中保存原因。
- 本地 Excel 生成程序读取的是达芬奇自己导出的 `.drt` 时间线快照。不会操作辅助功能，也不会写入达芬奇项目。

Mac 插件数据目录：`~/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/DaVinciSubtitleTool`。
Windows 插件数据目录：`%APPDATA%\Blackmagic Design\DaVinci Resolve\Support\Fusion\DaVinciSubtitleTool`。

## Excel 语言替换

打开目标时间线，运行 **工作区 → 脚本 → DaVinci Subtitle Replace**，选择翻译后的 `.xlsx`，再选择语言列。语言名称取自“字幕”表第 E 列起的完整非空表头，包含 EN，因此也可以切回英文。取消任一选择窗口都不会修改字幕。

保留“校验信息”工作表和字幕 ID。替换前检查帧率、起始时间码、轨道、片段起止帧和唯一 Text+ 节点；缺失翻译、重复 ID、公式、位置不匹配会阻止写入。应使用这份 Excel 对应的时间线，位置匹配不能证明另一条相同布局时间线的内容身份。当前支持导出格式中的相对片段帧位置。

自动备份保存在插件数据目录 `archive/before_replace__*.drt`。替换只写 StyledText，不改片段时长；逐条读取校验，失败尝试还原已写入文字。需要恢复整个时间线时可导入备份。不同语言的字体覆盖和长句排版需在画面中检查。

2026-10-28 已在运行中的 Resolve 中实测：执行已安装替换脚本，选择测试 Excel，在语言窗口选 PL，成功替换“字幕工具测试-PL”时间线的 4 条字幕。重新导出时间线并与 Excel PL 列比较，4/4 完全一致，轨道与起止帧未改变，备份可读取，项目已保存。此环境没有 io 和 bmd.readfile；请求使用时间线导出，响应通过 loadfile 在空环境中读取。
