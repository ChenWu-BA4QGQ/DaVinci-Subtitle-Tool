# DaVinci Subtitle Tool v1.1

从达芬奇当前时间线导出独立 Text+ 标题到 Excel，也可以从 Excel 选择语言，替换时间线上的字幕。普通“文本”标题会跳过。v1.1 修正了时间线从 `01:00:00:00` 等非零时间码开始时的字幕匹配问题。

Mac 上已安装插件。打开目标时间线后，使用 **工作区 → 脚本 → DaVinci Subtitle Export**；每次先选择保存文件夹，取消选择则不导出。成功后访达会自动打开所选文件夹。这台 Mac 的后台程序被系统阻止写入外接磁盘，请先选“文稿/Documents”中的文件夹。

安装和使用说明见 [plugin/README.md](plugin/README.md)。Windows 版仍需在达芬奇中实测。

`probe_resolve.lua` 和 `textplus_export_write_test.lua` 是早期验证脚本，不属于正式插件。不要对实际项目运行写入测试脚本。


Mac 助手已改为按需运行：仅在导出或读取 Excel 时启动，任务结束后退出；空闲时没有 Python 助手进程。Windows 打开达芬奇后手动启动辅助程序，关闭达芬奇后辅助程序退出。
