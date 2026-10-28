-- Export Text+ data from the current timeline and test text write access.
-- Each successfully written Text+ clip receives exactly one trailing "+".

local REPORT_DIR = "/tmp/DaVinciSubtitleToolReports"
local REPORT_PATH = REPORT_DIR .. "/textplus-export-write-test.json"
local STATUS_PATH = REPORT_DIR .. "/textplus-export-write-test-status.txt"

local function json_escape(value)
    local text = tostring(value or "")
    text = text:gsub("\\", "\\\\")
    text = text:gsub('"', '\\"')
    text = text:gsub("\b", "\\b")
    text = text:gsub("\f", "\\f")
    text = text:gsub("\n", "\\n")
    text = text:gsub("\r", "\\r")
    text = text:gsub("\t", "\\t")
    text = text:gsub("[%z\1-\31]", function(char)
        return string.format("\\u%04x", string.byte(char))
    end)
    return text
end

local function is_array(value)
    local count = 0
    local largest = 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return false, 0
        end
        count = count + 1
        largest = math.max(largest, key)
    end
    return count == largest, largest
end

local function json_encode(value)
    local value_type = type(value)
    if value == nil then
        return "null"
    elseif value_type == "boolean" then
        return value and "true" or "false"
    elseif value_type == "number" then
        return tostring(value)
    elseif value_type == "string" then
        return '"' .. json_escape(value) .. '"'
    elseif value_type ~= "table" then
        return '"' .. json_escape(tostring(value)) .. '"'
    end

    local array, length = is_array(value)
    local parts = {}
    if array then
        for index = 1, length do
            parts[#parts + 1] = json_encode(value[index])
        end
        return "[" .. table.concat(parts, ",") .. "]"
    end

    local keys = {}
    for key in pairs(value) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(left, right) return tostring(left) < tostring(right) end)
    for _, key in ipairs(keys) do
        parts[#parts + 1] = '"' .. json_escape(key) .. '":' .. json_encode(value[key])
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function write_text(path, text)
    if not io or not io.open then
        return false, "当前 Resolve Lua 环境未开放文件写入。"
    end
    local file, open_error = io.open(path, "w")
    if not file then
        return false, tostring(open_error)
    end
    file:write(text)
    file:close()
    return true
end

local function write_status(message)
    local ok, written = pcall(write_text, STATUS_PATH, tostring(message) .. "\n")
    return ok and written
end

local function safe_call(errors, label, callback)
    local ok, result = pcall(callback)
    if ok then
        return result
    end
    errors[#errors + 1] = { call = label, error = tostring(result) }
    return nil
end

local function run()
    write_status("正在读取当前时间线。")
    local resolve_app = resolve
    if not resolve_app and app and app.GetResolve then
        resolve_app = app:GetResolve()
    end
    if not resolve_app then
        error("无法取得 Resolve 对象。")
    end

    local errors = {}
    local project_manager = resolve_app:GetProjectManager()
    local project = project_manager and project_manager:GetCurrentProject()
    local timeline = project and project:GetCurrentTimeline()
    if not project then error("当前没有打开项目。") end
    if not timeline then error("当前没有打开时间线。") end

    local timeline_settings = safe_call(errors, "Timeline.GetSettings", function()
        return timeline:GetSettings()
    end) or {}
    local frame_rate = tonumber(timeline_settings.timelineFrameRate)
        or tonumber(timeline_settings.timelinePlaybackFrameRate)
        or tonumber(project:GetSetting("timelineFrameRate"))
        or 24
    local timeline_start_frame = tonumber(timeline:GetStartFrame()) or 0
    local track_count = tonumber(timeline:GetTrackCount("video")) or 0
    local items = {}

    for track_index = 1, track_count do
        local track_name = timeline:GetTrackName("video", track_index) or ("V" .. track_index)
        local track_items = timeline:GetItemListInTrack("video", track_index) or {}
        for item_index, item in ipairs(track_items) do
            local fusion_count = tonumber(safe_call(errors, "TimelineItem.GetFusionCompCount", function()
                return item:GetFusionCompCount()
            end)) or 0
            local text_tools = {}

            for comp_index = 1, fusion_count do
                local comp = safe_call(errors, "TimelineItem.GetFusionCompByIndex", function()
                    return item:GetFusionCompByIndex(comp_index)
                end)
                if comp then
                    local tools = safe_call(errors, "FusionComp.GetToolList", function()
                        return comp:GetToolList(false)
                    end) or {}
                    for _, tool in pairs(tools) do
                        local attrs = safe_call(errors, "Tool.GetAttrs", function()
                            return tool:GetAttrs()
                        end) or {}
                        local before = safe_call(errors, "Tool.GetInput(StyledText)", function()
                            return tool:GetInput("StyledText")
                        end)
                        if attrs.TOOLS_RegID == "TextPlus" or type(before) == "string" then
                            if type(before) == "string" then
                                text_tools[#text_tools + 1] = {
                                    comp = comp,
                                    comp_index = comp_index,
                                    tool = tool,
                                    tool_name = attrs.TOOLS_Name or attrs.TOOLS_RegID or "TextPlus",
                                    before = before,
                                }
                            end
                        end
                    end
                end
            end

            if #text_tools == 1 then
                local target = text_tools[1]
                local new_text = target.before
                if string.sub(new_text, -1) ~= "+" then
                    new_text = new_text .. "+"
                end

                local write_ok, write_result = pcall(function()
                    return target.tool:SetInput("StyledText", new_text)
                end)
                local after = safe_call(errors, "Tool.GetInput(StyledText) verify", function()
                    return target.tool:GetInput("StyledText")
                end)
                local verified = write_ok and after == new_text
                local status = verified and "success" or "failed"
                if not write_ok then
                    errors[#errors + 1] = { call = "Tool.SetInput(StyledText)", error = tostring(write_result) }
                elseif after ~= new_text then
                    errors[#errors + 1] = {
                        call = "Tool.SetInput(StyledText) verify",
                        error = "写入后的文字与预期不一致。",
                    }
                end

                items[#items + 1] = {
                    trackIndex = track_index,
                    trackName = track_name,
                    itemIndexOnTrack = item_index,
                    startFrame = tonumber(item:GetStart()),
                    endFrame = tonumber(item:GetEnd()),
                    durationFrames = tonumber(item:GetDuration()),
                    lastDisplayFrame = tonumber(item:GetEnd()) - 1,
                    nativeUniqueId = tostring(item:GetUniqueId() or ""),
                    fusionCompIndex = target.comp_index,
                    textToolName = tostring(target.tool_name),
                    textBefore = target.before,
                    textAfter = type(after) == "string" and after or "",
                    writeStatus = status,
                }
            elseif #text_tools > 1 then
                errors[#errors + 1] = {
                    call = "Text+ node selection",
                    error = "V" .. track_index .. " 第 " .. item_index .. " 个片段含多个文字节点，已跳过。",
                }
            end
        end
    end

    table.sort(items, function(left, right)
        if left.startFrame ~= right.startFrame then return left.startFrame < right.startFrame end
        if left.trackIndex ~= right.trackIndex then return left.trackIndex < right.trackIndex end
        if left.endFrame ~= right.endFrame then return left.endFrame < right.endFrame end
        return left.nativeUniqueId < right.nativeUniqueId
    end)

    local success_count = 0
    for index, item in ipairs(items) do
        item.id = string.format("SUB-%04d", index)
        if item.writeStatus == "success" then success_count = success_count + 1 end
    end

    local report = {
        createdAt = os.date("%Y-%m-%dT%H:%M:%S%z"),
        resolveVersion = tostring(resolve_app:GetVersionString() or ""),
        projectName = tostring(project:GetName() or ""),
        timelineName = tostring(timeline:GetName() or ""),
        timelineUniqueId = tostring(timeline:GetUniqueId() or ""),
        timelineStartFrame = timeline_start_frame,
        timelineStartTimecode = tostring(timeline:GetStartTimecode() or "00:00:00:00"),
        frameRate = frame_rate,
        itemCount = #items,
        writeSuccessCount = success_count,
        writeFailureCount = #items - success_count,
        items = items,
        errors = errors,
    }

    local report_written, report_error = write_text(REPORT_PATH, json_encode(report) .. "\n")
    write_status(
        "完成。Text+：" .. #items .. "，写入成功：" .. success_count
        .. "，写入失败：" .. (#items - success_count) .. "。"
    )
    print("Text+ export/write test complete")
    print("Timeline: " .. report.timelineName)
    print("Text+ items: " .. report.itemCount)
    print("Write success: " .. report.writeSuccessCount)
    print("Write failed: " .. report.writeFailureCount)
    if report_written then
        print("Report: " .. REPORT_PATH)
    else
        print("Report file unavailable: " .. tostring(report_error))
    end
end

local ok, error_message = pcall(run)
if not ok then
    write_status("失败：" .. tostring(error_message))
    print("Text+ export/write test failed")
    print(tostring(error_message))
end
