-- Replace Text+ text on the currently open timeline using translated Excel columns.
local dialog_comp
local function run()
    local app = resolve or bmd.scriptapp("Resolve")
    local project = assert(app:GetProjectManager():GetCurrentProject(), "请先打开项目")
    local timeline = assert(project:GetCurrentTimeline(), "请先打开目标时间线")
    for track = 1, timeline:GetTrackCount("video") do
        for _, item in ipairs(timeline:GetItemListInTrack("video", track) or {}) do
            if item:GetFusionCompCount() > 0 then
                dialog_comp = item:GetFusionCompByIndex(1)
                break
            end
        end
        if dialog_comp then break end
    end
    assert(dialog_comp, "当前时间线没有可替换的 Fusion / Text+ 片段")
    local path = fusion:RequestFile()
    if not path or path == "" then return end
    assert(path:lower():match("%.xlsx$"), "请选择 .xlsx 文件")
    local root = fusion:MapPath("UserData:/DaVinciSubtitleTool/")
    local token = tostring(bmd.createuuid()):gsub("[^%w%-]", "")
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local encoded = {}
for index = 1, #path, 3 do
    local a, b, c = path:byte(index, index + 2)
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

    local base = root .. "inbox/import__" .. token .. "__" .. table.concat(encoded)
    assert(#("import__" .. token .. "__" .. table.concat(encoded) .. ".drt") <= 240,
        "Excel 路径过长，请把文件移动到较短的路径后再选择")
    assert(timeline:Export(base .. ".drt", app.EXPORT_DRT, app.EXPORT_NONE), "无法提交 Excel 读取请求")
    local data
    for attempt = 1, 100 do
        local ok, result = pcall(function()
            local chunk = loadfile(base .. ".setting")
            if chunk then
                setfenv(chunk, {})
                return chunk()
            end
        end)
        if ok and type(result) == "table" then
            data = result
            break
        end
        bmd.wait(0.1)
    end
    assert(data, "Excel 读取超时，请重新运行安装程序以启动后台助手")
    assert(not data.error, data.error)
    local choice = dialog_comp:AskUser("替换字幕：" .. timeline:GetName(), {
        {"language", Name = "字幕语言", "Dropdown", Options = data.languages, Default = 0},
    })
    if not choice then return end
    local language = tonumber(choice.language) + 1
    assert(data.languages[language], "未选择语言")
    assert(tonumber(timeline:GetSetting("timelineFrameRate")) == data.fps, "时间线帧率与 Excel 不一致")
    assert(tonumber(timeline:GetStartFrame()) == data.start, "时间线起始帧与 Excel 不一致")
    assert(timeline:GetStartTimecode():gsub(":", "") == data.tc, "时间线起始时间码与 Excel 不一致")
    local pending, used = {}, {}
    for _, row in ipairs(data.rows) do
        local text = row[4 + language]
        assert(text and text:match("%S"), row[1] .. "：所选语言为空，未执行替换")
        local matches = {}
        for _, item in ipairs(timeline:GetItemListInTrack("video", row[2]) or {}) do
            local start = tonumber(item:GetStart())
            local finish = tonumber(item:GetEnd())
            if start - data.start == row[3] and finish - data.start == row[4] then
                matches[#matches + 1] = item
            end
        end
        assert(#matches == 1, row[1] .. "：找不到唯一匹配片段")
        local item = matches[1]
        local id = tostring(item:GetUniqueId())
        assert(not used[id], "多个字幕行匹配了同一个片段")
        used[id] = true
        local nodes = {}
        for index = 1, item:GetFusionCompCount() do
            local comp = item:GetFusionCompByIndex(index)
            for _, tool in pairs(comp:GetToolList(false, "TextPlus") or {}) do
                nodes[#nodes + 1] = tool
            end
        end
        assert(#nodes == 1, row[1] .. "：需要恰好一个 Text+ 节点")
        local before = nodes[1]:GetInput("StyledText")
        assert(type(before) == "string", "无法读取原字幕")
        pending[#pending + 1] = {tool = nodes[1], before = before, text = text}
    end
    assert(project:GetCurrentTimeline():GetUniqueId() == timeline:GetUniqueId(), "当前时间线已改变，请重新运行")
    local backup = root .. "archive/before_replace__" .. token .. ".drt"
    assert(timeline:Export(backup, app.EXPORT_DRT, app.EXPORT_NONE), "无法备份时间线，已停止")
    local touched = {}
    local ok, err = pcall(function()
        for _, edit in ipairs(pending) do
            touched[#touched + 1] = edit
            edit.tool:SetInput("StyledText", edit.text)
            assert(edit.tool:GetInput("StyledText") == edit.text, "字幕写入校验失败")
        end
    end)
    if not ok then
        local restored = true
        for _, edit in ipairs(touched) do
            local success = pcall(function()
                edit.tool:SetInput("StyledText", edit.before)
                assert(edit.tool:GetInput("StyledText") == edit.before)
            end)
            restored = restored and success
        end
        error(tostring(err) .. (restored and "；已还原文字。" or "；还原不完整，请导入备份：" .. backup))
    end
    dialog_comp:AskUser("已替换 " .. #pending .. " 条字幕 · " .. data.languages[language], {
        {"message", Name = "备份文件", "Text", Default = backup, ReadOnly = true},
    })
end
local ok, err = pcall(run)
if not ok then
    print("字幕替换失败：" .. tostring(err))
    if dialog_comp then dialog_comp:AskUser("字幕替换失败", {{"error", Name = "原因", "Text", Default = tostring(err), ReadOnly = true}}) end
end
