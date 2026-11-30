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
    local root = fusion:MapPath("UserData:/DaVinciSubtitleTool/")
    local on_demand = bmd.direxists(root .. "requests/")
    local native_picker = bmd.direxists(root .. "mac_picker/")
    local path = ""
    if not native_picker then
        path = fusion:RequestFile()
        if not path or path == "" then return end
        assert(path:lower():match("%.xlsx$"), "请选择 .xlsx 文件")
    end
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

    local source = native_picker and "pick" or table.concat(encoded)
    local name = "import__" .. token .. "__" .. source
    local base = root .. (on_demand and "requests/" or "inbox/") .. name
    local response = on_demand and (root .. "responses/" .. name .. ".setting") or (base .. ".setting")
    assert(#("import__" .. token .. "__" .. source .. ".drt") <= 240,
        "Excel 路径过长，请把文件移动到较短的路径后再选择")
    assert(timeline:Export(base .. ".drt", app.EXPORT_DRT, app.EXPORT_NONE), "无法提交 Excel 读取请求")
    local data
    for attempt = 1, (native_picker and 3400 or 600) do
        local ok, result = pcall(function()
            local chunk = loadfile(response)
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
    assert(data, "Excel 读取超时，请查看助手日志或重新安装插件")
    assert(not data.error, data.error)
    if data.cancelled then return end
    local choice = dialog_comp:AskUser("替换字幕：" .. timeline:GetName(), {
        {"language", Name = "字幕语言", "Dropdown", Options = data.languages, Default = 0},
    })
    if not choice then return end
    local language = tonumber(choice.language) + 1
    assert(data.languages[language], "未选择语言")
    assert(tonumber(timeline:GetSetting("timelineFrameRate")) == data.fps, "时间线帧率与 Excel 不一致")
    assert(tonumber(timeline:GetStartFrame()) == data.start, "时间线起始帧与 Excel 不一致")
    assert(timeline:GetStartTimecode():gsub(":", "") == data.tc, "时间线起始时间码与 Excel 不一致")
    -- Resolve reports absolute frames. Exported workbooks can store absolute
    -- or timeline-relative frames; require one consistent basis for every row.
    local items_by_track = {}
    for _, row in ipairs(data.rows) do
        local track = row[2]
        if not items_by_track[track] then
            items_by_track[track] = timeline:GetItemListInTrack("video", track) or {}
        end
    end
    local function match_rows(offset)
        local matched = {}
        for index, row in ipairs(data.rows) do
            for _, item in ipairs(items_by_track[row[2]]) do
                if tonumber(item:GetStart()) == row[3] + offset and tonumber(item:GetEnd()) == row[4] + offset then
                    if matched[index] then return nil, row[1] end
                    matched[index] = item
                end
            end
            if not matched[index] then return nil, row[1] end
        end
        return matched
    end
    local absolute, missing = match_rows(0)
    local relative
    if data.start ~= 0 then relative = match_rows(data.start) end
    assert(not (absolute and relative), "两种帧号都能匹配到片段，无法确定目标。请核对 Excel 和时间线。")
    local matched = assert(absolute or relative, (missing or "字幕") .. "：找不到唯一匹配片段，请核对时间线和字幕位置。")

    local pending, used = {}, {}
    for index, row in ipairs(data.rows) do
        local text = row[4 + language]
        assert(text and text:match("%S"), row[1] .. "：所选语言为空，未执行替换")
        local item = matched[index]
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
