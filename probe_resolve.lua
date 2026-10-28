-- Read-only probe for DaVinci Resolve timeline title items.
-- This script only calls read methods and writes a JSON report.

local PROJECT_DIR = "/Volumes/Meadow(Mac)/Video Tool 2/DaVinci Subtitle Tool"
local REPORTS_DIR = "/tmp/DaVinciSubtitleToolReports"
local STATUS_PATH = REPORTS_DIR .. "/last-run-status.txt"
local MAX_COLLECTION_ITEMS = 500
local TEXT_HINTS = { "text", "title", "styled", "caption", "subtitle", "文本", "标题", "字幕" }

local errors = {}

local function write_status(message)
    local file = io.open(STATUS_PATH, "w")
    if file then
        file:write(os.date("%Y-%m-%d %H:%M:%S %z"))
        file:write("\n")
        file:write(tostring(message))
        file:write("\n")
        file:close()
    end
end

write_status("探针脚本已开始执行。")

local function safe_call(label, fn)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    errors[#errors + 1] = {
        call = label,
        error = tostring(value),
    }
    return nil
end

local function looks_text_related(...)
    local parts = {}
    for index = 1, select("#", ...) do
        local value = select(index, ...)
        if value ~= nil then
            parts[#parts + 1] = string.lower(tostring(value))
        end
    end
    local joined = table.concat(parts, " ")
    for _, hint in ipairs(TEXT_HINTS) do
        if string.find(joined, hint, 1, true) then
            return true
        end
    end
    return false
end

local function json_escape(value)
    local text = tostring(value)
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

local function sorted_keys(value)
    local keys = {}
    for key in pairs(value) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(left, right)
        return tostring(left) < tostring(right)
    end)
    return keys
end

local function is_array(value)
    local count = 0
    local largest = 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            return false, 0
        end
        count = count + 1
        if key > largest then
            largest = key
        end
    end
    return count == largest, largest
end

local function json_encode(value, depth, seen)
    depth = depth or 0
    seen = seen or {}
    if depth > 8 then
        return '"<maximum depth reached>"'
    end

    local value_type = type(value)
    if value == nil then
        return "null"
    elseif value_type == "boolean" then
        return value and "true" or "false"
    elseif value_type == "number" then
        if value ~= value or value == math.huge or value == -math.huge then
            return "null"
        end
        return tostring(value)
    elseif value_type == "string" then
        return '"' .. json_escape(value) .. '"'
    elseif value_type ~= "table" then
        return '"<' .. json_escape(value_type .. ": " .. tostring(value)) .. '>"'
    end

    if seen[value] then
        return '"<cycle>"'
    end
    seen[value] = true

    local array, length = is_array(value)
    local parts = {}
    if array then
        local limit = math.min(length, MAX_COLLECTION_ITEMS)
        for index = 1, limit do
            parts[#parts + 1] = json_encode(value[index], depth + 1, seen)
        end
        seen[value] = nil
        return "[" .. table.concat(parts, ",") .. "]"
    end

    local keys = sorted_keys(value)
    local limit = math.min(#keys, MAX_COLLECTION_ITEMS)
    for index = 1, limit do
        local key = keys[index]
        parts[#parts + 1] = '"' .. json_escape(key) .. '":' .. json_encode(value[key], depth + 1, seen)
    end
    seen[value] = nil
    return "{" .. table.concat(parts, ",") .. "}"
end

local function object_methods(value)
    local methods = {}
    local ok, metatable = pcall(getmetatable, value)
    if not ok or type(metatable) ~= "table" then
        return methods
    end
    for key in pairs(metatable) do
        if type(key) == "string" and string.sub(key, 1, 1) ~= "_" then
            methods[#methods + 1] = key
        end
    end
    table.sort(methods)
    return methods
end

local function probe_fusion_input(tool, input_key, input_object, current_time, prefix)
    local attrs = safe_call(prefix .. ".GetAttrs", function()
        return input_object:GetAttrs()
    end) or {}
    local input_id = attrs.INPS_ID
    local input_name = attrs.INPS_Name
    local result = {
        key = tostring(input_key),
        id = input_id,
        name = input_name,
        attrs = attrs,
    }

    if looks_text_related(input_key, input_id, input_name) then
        result.value = safe_call(prefix .. ".value", function()
            return tool:GetInput(tostring(input_id or input_key), current_time)
        end)
    end
    return result
end

local function probe_fusion_comp(comp, comp_index, prefix)
    local current_time = safe_call(prefix .. ".CurrentTime", function()
        return comp.CurrentTime
    end)
    local tool_list = safe_call(prefix .. ".GetToolList", function()
        return comp:GetToolList(false)
    end) or {}
    local tools = {}
    local tool_count = 0

    for tool_key, tool in pairs(tool_list) do
        tool_count = tool_count + 1
        if tool_count > MAX_COLLECTION_ITEMS then
            break
        end
        local tool_prefix = prefix .. ".tool[" .. tostring(tool_key) .. "]"
        local tool_attrs = safe_call(tool_prefix .. ".GetAttrs", function()
            return tool:GetAttrs()
        end) or {}
        local input_list = safe_call(tool_prefix .. ".GetInputList", function()
            return tool:GetInputList()
        end) or {}
        local inputs = {}
        local input_count = 0
        for input_key, input_object in pairs(input_list) do
            input_count = input_count + 1
            if input_count > MAX_COLLECTION_ITEMS then
                break
            end
            inputs[#inputs + 1] = probe_fusion_input(
                tool,
                input_key,
                input_object,
                current_time,
                tool_prefix .. ".input[" .. tostring(input_key) .. "]"
            )
        end
        tools[#tools + 1] = {
            key = tostring(tool_key),
            attrs = tool_attrs,
            methods = object_methods(tool),
            inputs = inputs,
        }
    end

    return {
        index = comp_index,
        current_time = current_time,
        methods = object_methods(comp),
        tools = tools,
    }
end

local function probe_timeline_item(item, track_index, track_name, item_index)
    local prefix = "video track " .. track_index .. " item " .. item_index
    local name = safe_call(prefix .. ".GetName", function() return item:GetName() end)
    local item_type = safe_call(prefix .. ".GetType", function() return item:GetType() end)
    local start_frame = safe_call(prefix .. ".GetStart", function() return item:GetStart() end)
    local end_frame = safe_call(prefix .. ".GetEnd", function() return item:GetEnd() end)
    local duration = safe_call(prefix .. ".GetDuration", function() return item:GetDuration() end)
    local unique_id = safe_call(prefix .. ".GetUniqueId", function() return item:GetUniqueId() end)
    local properties = safe_call(prefix .. ".GetProperties", function() return item:GetProperties() end)
    local fusion_count = safe_call(prefix .. ".GetFusionCompCount", function()
        return item:GetFusionCompCount()
    end) or 0
    local fusion_names = safe_call(prefix .. ".GetFusionCompNameList", function()
        return item:GetFusionCompNameList()
    end)
    local media_pool_object = safe_call(prefix .. ".GetMediaPoolItem", function()
        return item:GetMediaPoolItem()
    end)

    local media_pool_item = nil
    if media_pool_object then
        media_pool_item = {
            name = safe_call(prefix .. ".MediaPoolItem.GetName", function()
                return media_pool_object:GetName()
            end),
            unique_id = safe_call(prefix .. ".MediaPoolItem.GetUniqueId", function()
                return media_pool_object:GetUniqueId()
            end),
            clip_properties = safe_call(prefix .. ".MediaPoolItem.GetClipProperty", function()
                return media_pool_object:GetClipProperty()
            end),
        }
    end

    local fusion_comps = {}
    for comp_index = 1, tonumber(fusion_count) or 0 do
        local comp = safe_call(prefix .. ".GetFusionCompByIndex(" .. comp_index .. ")", function()
            return item:GetFusionCompByIndex(comp_index)
        end)
        if comp then
            fusion_comps[#fusion_comps + 1] = probe_fusion_comp(
                comp,
                comp_index,
                prefix .. ".FusionComp[" .. comp_index .. "]"
            )
        end
    end

    local last_display_frame = nil
    if type(end_frame) == "number" then
        last_display_frame = end_frame - 1
    end

    return {
        track_index = track_index,
        track_name = track_name,
        item_index_on_track = item_index,
        name = name,
        type = item_type,
        start_frame = start_frame,
        end_frame_exclusive = end_frame,
        last_display_frame = last_display_frame,
        duration_frames = duration,
        unique_id = unique_id,
        looks_like_title_candidate = looks_text_related(name, item_type) or (tonumber(fusion_count) or 0) > 0,
        properties = properties,
        media_pool_item = media_pool_item,
        fusion_comp_count = fusion_count,
        fusion_comp_names = fusion_names,
        fusion_comps = fusion_comps,
        methods = object_methods(item),
    }
end

local function run_probe()
    write_status("正在取得 Resolve 对象。")
    local resolve_app = resolve
    if not resolve_app and app and app.GetResolve then
        resolve_app = app:GetResolve()
    end
    if not resolve_app then
        error("无法从 Resolve 内部控制台取得 Resolve 对象。")
    end

    write_status("已取得 Resolve 对象，正在读取当前项目和时间线。")
    local project_manager = safe_call("Resolve.GetProjectManager", function()
        return resolve_app:GetProjectManager()
    end)
    local project = project_manager and safe_call("ProjectManager.GetCurrentProject", function()
        return project_manager:GetCurrentProject()
    end)
    local timeline = project and safe_call("Project.GetCurrentTimeline", function()
        return project:GetCurrentTimeline()
    end)

    if not project then
        error("Resolve 当前没有打开项目。")
    end
    if not timeline then
        error("Resolve 当前没有打开时间线。")
    end

    write_status("已取得当前项目和时间线，正在读取视频轨。")
    local version = safe_call("Resolve.GetVersionString", function() return resolve_app:GetVersionString() end)
    local project_name = safe_call("Project.GetName", function() return project:GetName() end)
    local project_id = safe_call("Project.GetUniqueId", function() return project:GetUniqueId() end)
    local timeline_name = safe_call("Timeline.GetName", function() return timeline:GetName() end)
    local timeline_id = safe_call("Timeline.GetUniqueId", function() return timeline:GetUniqueId() end)
    local timeline_settings = safe_call("Timeline.GetSettings", function() return timeline:GetSettings() end) or {}
    local track_count = safe_call("Timeline.GetTrackCount(video)", function()
        return timeline:GetTrackCount("video")
    end) or 0

    local tracks = {}
    local items = {}
    for track_index = 1, tonumber(track_count) or 0 do
        write_status("正在读取视频轨 V" .. tostring(track_index) .. "。")
        local track_name = safe_call("Timeline.GetTrackName(video, " .. track_index .. ")", function()
            return timeline:GetTrackName("video", track_index)
        end) or ("V" .. track_index)
        local track_items = safe_call("Timeline.GetItemListInTrack(video, " .. track_index .. ")", function()
            return timeline:GetItemListInTrack("video", track_index)
        end) or {}
        tracks[#tracks + 1] = {
            track_index = track_index,
            track_name = track_name,
            item_count = #track_items,
        }
        for item_index, item in ipairs(track_items) do
            write_status(
                "正在读取 V" .. tostring(track_index) .. " 的第 " .. tostring(item_index) .. " 个片段。"
            )
            items[#items + 1] = probe_timeline_item(item, track_index, track_name, item_index)
        end
    end

    local title_candidate_count = 0
    local fusion_item_count = 0
    for _, item in ipairs(items) do
        if item.looks_like_title_candidate then
            title_candidate_count = title_candidate_count + 1
        end
        if (tonumber(item.fusion_comp_count) or 0) > 0 then
            fusion_item_count = fusion_item_count + 1
        end
    end

    local report = {
        probe = {
            mode = "read-only",
            language = "Lua 5.1",
            created_at = os.date("%Y-%m-%dT%H:%M:%S%z"),
            script = PROJECT_DIR .. "/probe_resolve.lua",
        },
        resolve = { version = version },
        project = { name = project_name, unique_id = project_id },
        timeline = {
            name = timeline_name,
            unique_id = timeline_id,
            start_frame = safe_call("Timeline.GetStartFrame", function() return timeline:GetStartFrame() end),
            end_frame = safe_call("Timeline.GetEndFrame", function() return timeline:GetEndFrame() end),
            start_timecode = safe_call("Timeline.GetStartTimecode", function() return timeline:GetStartTimecode() end),
            settings = timeline_settings,
        },
        tracks = tracks,
        items = items,
        summary = {
            video_track_count = tonumber(track_count) or 0,
            timeline_item_count = #items,
            title_candidate_count = title_candidate_count,
            fusion_item_count = fusion_item_count,
            error_count = #errors,
        },
        errors = errors,
    }

    write_status("片段读取完成，正在生成 JSON 报告。")
    local timestamp = os.date("%Y%m%d-%H%M%S")
    local report_path = REPORTS_DIR .. "/resolve-probe-" .. timestamp .. ".json"
    local file, open_error = io.open(report_path, "w")
    if not file then
        error("无法写入报告：" .. tostring(open_error))
    end
    file:write(json_encode(report))
    file:write("\n")
    file:close()

    print("")
    print("DaVinci Subtitle Tool - read-only scan complete")
    print("Resolve: " .. tostring(version))
    print("Project: " .. tostring(project_name))
    print("Timeline: " .. tostring(timeline_name))
    print("Video tracks: " .. tostring(track_count))
    print("Timeline items: " .. tostring(#items))
    print("Possible title items: " .. tostring(title_candidate_count))
    print("Fusion items: " .. tostring(fusion_item_count))
    print("Read errors: " .. tostring(#errors))
    print("Report: " .. report_path)
    return report_path
end

local ok, result = pcall(run_probe)
if not ok then
    write_status("扫描失败：" .. tostring(result))
    print("")
    print("DaVinci Subtitle Tool - scan failed")
    print(tostring(result))
else
    write_status("扫描完成。\n报告：" .. tostring(result))
end

