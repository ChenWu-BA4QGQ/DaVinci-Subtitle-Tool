-- DaVinci Resolve Free/Studio: export the selected timeline for the local Excel helper.
-- This only creates a .drt snapshot; it never changes the project or title clips.

local app = resolve or (bmd and bmd.scriptapp and bmd.scriptapp("Resolve"))
assert(app, "无法连接 DaVinci Resolve。")
local project = assert(app:GetProjectManager():GetCurrentProject(), "请先打开项目。")
local timeline = assert(project:GetCurrentTimeline(), "请先打开要导出的时间线。")
local root = fusion:MapPath("UserData:/DaVinciSubtitleTool/")
local inbox = root .. (bmd.direxists(root .. "requests/") and "requests/" or "inbox/")
assert(bmd.direxists(inbox), "导出插件尚未安装完整：缺少 inbox 文件夹。")

local folder = fusion:RequestDir()
if not folder or folder == "" then
    print("字幕插件：已取消导出。")
    return
end
assert(bmd.direxists(folder), "所选文件夹不存在。")

local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local encoded = {}
for index = 1, #folder, 3 do
    local a, b, c = folder:byte(index, index + 2)
    local value = a * 65536 + (b or 0) * 256 + (c or 0)
    local x = math.floor(value / 262144) % 64 + 1
    local y = math.floor(value / 4096) % 64 + 1
    encoded[#encoded + 1] = alphabet:sub(x, x) .. alphabet:sub(y, y)
    if b then
        local z = math.floor(value / 64) % 64 + 1
        encoded[#encoded + 1] = alphabet:sub(z, z)
    end
    if c then
        local z = value % 64 + 1
        encoded[#encoded + 1] = alphabet:sub(z, z)
    end
end

local fps = tonumber(timeline:GetSetting("timelineFrameRate"))
    or tonumber(project:GetSetting("timelineFrameRate"))
assert(fps and fps > 0 and fps % 1 == 0, "当前时间线帧率暂不支持，请检查项目设置。")
local start_frame = tonumber(timeline:GetStartFrame()) or 0
local start_tc = tostring(timeline:GetStartTimecode() or "00:00:00:00")
assert(start_tc:match("^%d%d:%d%d:%d%d:%d%d$"), "当前时间线的起始时间码无法识别。")

local uuid = tostring(bmd.createuuid()):gsub("[^%w%-]", "")
local name = string.format("export__%d__%d__%s__%s__%s.drt",
    fps, start_frame, start_tc:gsub(":", ""), uuid, table.concat(encoded))
assert(#name <= 240, "文件夹路径过长，请选择路径较短的文件夹。")
local snapshot = inbox .. name
assert(timeline:Export(snapshot, app.EXPORT_DRT, app.EXPORT_NONE), "时间线导出失败。")

print("字幕插件：已接收时间线“" .. timeline:GetName() .. "”，正在生成 Excel。保存位置：" .. folder)
print("字幕插件：" .. snapshot)
