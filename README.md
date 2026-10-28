# DaVinci Subtitle Tool

当前可用功能：从达芬奇当前时间线只读导出独立 Text+ 标题到 Excel。普通“文本”标题会跳过。

Mac 上已安装插件。打开目标时间线后，使用 **工作区 → 脚本 → DaVinci Subtitle Export**；每次先选择保存文件夹，取消选择则不导出。成功后访达会自动打开所选文件夹。这台 Mac 的后台程序被系统阻止写入外接磁盘，请先选“文稿/Documents”中的文件夹。

插件源代码、Mac/Windows 安装程序和导出规则见 [plugin/README.md](plugin/README.md)。Windows 代码已准备，但仍需在 Windows 版 Resolve 上实测。

`probe_resolve.lua` 和 `textplus_export_write_test.lua` 是早期验证脚本，不属于正式插件。不要对实际项目运行写入测试脚本。

