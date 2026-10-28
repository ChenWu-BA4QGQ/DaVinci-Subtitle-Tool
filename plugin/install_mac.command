#!/bin/zsh
set -e

here="${0:A:h}"
fusion_root="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion"
tool_root="$fusion_root/DaVinciSubtitleTool"
scripts_dir="$fusion_root/Scripts/Utility"
agent="$HOME/Library/LaunchAgents/com.davinci-subtitle-tool.helper.plist"
python_bin="$(command -v python3)"

mkdir -p "$tool_root/inbox" "$tool_root/archive" "$tool_root/failures" "$scripts_dir" "${agent:h}"
cp "$here/subtitle_import.py" "$tool_root/subtitle_import.py"
cp "$here/DaVinci Subtitle Replace.lua" "$scripts_dir/DaVinci Subtitle Replace.lua"
cp "$here/subtitle_helper.py" "$tool_root/subtitle_helper.py"
cp "$here/DaVinci Subtitle Export.lua" "$scripts_dir/DaVinci Subtitle Export.lua"
rm -f "$scripts_dir/设置字幕导出文件夹.lua"

cat > "$agent" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.davinci-subtitle-tool.helper</string>
<key>ProgramArguments</key><array>
<string>$python_bin</string><string>$tool_root/subtitle_helper.py</string>
<string>--root</string><string>$tool_root</string>
</array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>StandardOutPath</key><string>$tool_root/helper.log</string>
<key>StandardErrorPath</key><string>$tool_root/helper-error.log</string>
</dict></plist>
EOF

launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$agent"
echo "安装完成。请在达芬奇使用 工作区 → 脚本 → DaVinci Subtitle Export。"
echo "每次导出都会弹出文件夹选择窗口。"
