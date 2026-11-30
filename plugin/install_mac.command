#!/bin/zsh
set -e

here="${0:A:h}"
fusion_root="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion"
tool_root="$fusion_root/DaVinciSubtitleTool"
scripts_dir="$fusion_root/Scripts/Utility"
agent="$HOME/Library/LaunchAgents/com.davinci-subtitle-tool.helper.plist"
python_bin="$(command -v python3)"

# Build before replacing the installed scripts, so a compiler error leaves the
# existing installation usable. The picker receives access through NSOpenPanel.
picker_build="$(mktemp -d)"
trap 'rm -rf "$picker_build"' EXIT
picker_app="$picker_build/SubtitleFilePicker.app"
mkdir -p "$picker_app/Contents/MacOS"
xcrun swiftc -target "$(uname -m)-apple-macosx11.0" -module-cache-path "$picker_build/module-cache" "$here/SubtitleFilePicker.swift" -o "$picker_app/Contents/MacOS/SubtitleFilePicker"
cat > "$picker_app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SubtitleFilePicker</string>
<key>CFBundleIdentifier</key><string>com.davinci-subtitle-tool.file-picker</string>
<key>CFBundleName</key><string>字幕文件选择</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>11.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
EOF
codesign --force --sign - "$picker_app"

mkdir -p "$tool_root/requests" "$tool_root/responses" "$tool_root/archive" "$tool_root/failures" "$scripts_dir" "${agent:h}"
mkdir -p "$tool_root/mac_picker"
ditto "$picker_app" "$tool_root/mac_picker/SubtitleFilePicker.app"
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
<string>--root</string><string>$tool_root</string><string>--once</string>
</array>
<key>QueueDirectories</key><array><string>$tool_root/requests</string></array>
<key>ThrottleInterval</key><integer>1</integer>
<key>StandardOutPath</key><string>$tool_root/helper.log</string>
<key>StandardErrorPath</key><string>$tool_root/helper-error.log</string>
</dict></plist>
EOF

launchctl bootout "gui/$(id -u)" "$agent" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$agent"
echo "安装完成。请在达芬奇使用 工作区 → 脚本 → DaVinci Subtitle Export。"
echo "每次导出都会弹出文件夹选择窗口。"
