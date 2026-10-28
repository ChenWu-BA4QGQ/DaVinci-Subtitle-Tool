"""Read-only probe for DaVinci Resolve timeline title items.

Run this file from Resolve's Python console. It only calls Get*/read methods
and writes a JSON report next to this project. It never changes the project.
"""

from __future__ import annotations

import json
import traceback
from datetime import datetime
from pathlib import Path
from typing import Any, Callable


PROJECT_DIR = Path("/Volumes/Meadow(Mac)/Video Tool 2/DaVinci Subtitle Tool")
REPORTS_DIR = PROJECT_DIR / "reports"
MAX_COLLECTION_ITEMS = 500
TEXT_HINTS = ("text", "title", "styled", "caption", "subtitle", "文本", "标题", "字幕")


def safe_call(label: str, function: Callable[[], Any], errors: list[dict[str, str]]) -> Any:
    try:
        return function()
    except Exception as exc:  # Resolve's native objects raise several exception types.
        errors.append({"call": label, "error": f"{type(exc).__name__}: {exc}"})
        return None


def json_safe(value: Any, depth: int = 0) -> Any:
    """Convert Resolve/Fusion values into bounded JSON-safe data."""
    if depth > 6:
        return "<maximum depth reached>"
    if value is None or isinstance(value, (bool, int, float, str)):
        return value
    if isinstance(value, dict):
        items = list(value.items())[:MAX_COLLECTION_ITEMS]
        return {str(key): json_safe(item, depth + 1) for key, item in items}
    if isinstance(value, (list, tuple, set)):
        return [json_safe(item, depth + 1) for item in list(value)[:MAX_COLLECTION_ITEMS]]
    return f"<{type(value).__name__}: {value!s}>"


def public_methods(value: Any) -> list[str]:
    try:
        return sorted(name for name in dir(value) if not name.startswith("_"))
    except Exception:
        return []


def looks_text_related(*values: Any) -> bool:
    joined = " ".join(str(value).lower() for value in values if value is not None)
    return any(hint in joined for hint in TEXT_HINTS)


def probe_fusion_input(
    tool: Any,
    input_key: Any,
    input_object: Any,
    current_time: Any,
    errors: list[dict[str, str]],
) -> dict[str, Any]:
    prefix = f"Fusion input {input_key}"
    attrs = safe_call(f"{prefix}.GetAttrs", lambda: input_object.GetAttrs(), errors) or {}
    input_id = attrs.get("INPS_ID") if isinstance(attrs, dict) else None
    input_name = attrs.get("INPS_Name") if isinstance(attrs, dict) else None

    result: dict[str, Any] = {
        "key": str(input_key),
        "id": input_id,
        "name": input_name,
        "attrs": json_safe(attrs),
    }

    if looks_text_related(input_key, input_id, input_name):
        value = safe_call(
            f"{prefix}.value",
            lambda: tool.GetInput(str(input_id or input_key), current_time),
            errors,
        )
        result["value"] = json_safe(value)
    return result


def probe_fusion_comp(comp: Any, comp_index: int, errors: list[dict[str, str]]) -> dict[str, Any]:
    prefix = f"Fusion comp {comp_index}"
    current_time = safe_call(f"{prefix}.CurrentTime", lambda: comp.CurrentTime, errors)
    tool_list = safe_call(f"{prefix}.GetToolList", lambda: comp.GetToolList(False), errors) or {}
    tools: list[dict[str, Any]] = []

    if isinstance(tool_list, dict):
        tool_entries = list(tool_list.items())
    elif isinstance(tool_list, (list, tuple)):
        tool_entries = list(enumerate(tool_list, start=1))
    else:
        tool_entries = []

    for tool_key, tool in tool_entries[:MAX_COLLECTION_ITEMS]:
        tool_attrs = safe_call(f"{prefix}.tool[{tool_key}].GetAttrs", lambda t=tool: t.GetAttrs(), errors) or {}
        input_list = safe_call(
            f"{prefix}.tool[{tool_key}].GetInputList",
            lambda t=tool: t.GetInputList(),
            errors,
        ) or {}

        if isinstance(input_list, dict):
            input_entries = list(input_list.items())
        elif isinstance(input_list, (list, tuple)):
            input_entries = list(enumerate(input_list, start=1))
        else:
            input_entries = []

        inputs = [
            probe_fusion_input(tool, key, input_object, current_time, errors)
            for key, input_object in input_entries[:MAX_COLLECTION_ITEMS]
        ]
        tools.append(
            {
                "key": str(tool_key),
                "attrs": json_safe(tool_attrs),
                "methods": public_methods(tool),
                "inputs": inputs,
            }
        )

    return {
        "index": comp_index,
        "current_time": json_safe(current_time),
        "methods": public_methods(comp),
        "tools": tools,
    }


def probe_timeline_item(
    item: Any,
    track_index: int,
    track_name: str,
    item_index: int,
    errors: list[dict[str, str]],
) -> dict[str, Any]:
    prefix = f"video track {track_index} item {item_index}"
    name = safe_call(f"{prefix}.GetName", lambda: item.GetName(), errors)
    item_type = safe_call(f"{prefix}.GetType", lambda: item.GetType(), errors)
    start = safe_call(f"{prefix}.GetStart", lambda: item.GetStart(), errors)
    end = safe_call(f"{prefix}.GetEnd", lambda: item.GetEnd(), errors)
    duration = safe_call(f"{prefix}.GetDuration", lambda: item.GetDuration(), errors)
    unique_id = safe_call(f"{prefix}.GetUniqueId", lambda: item.GetUniqueId(), errors)
    properties = safe_call(f"{prefix}.GetProperties", lambda: item.GetProperties(), errors)
    fusion_count = safe_call(f"{prefix}.GetFusionCompCount", lambda: item.GetFusionCompCount(), errors) or 0
    fusion_names = safe_call(f"{prefix}.GetFusionCompNameList", lambda: item.GetFusionCompNameList(), errors)
    media_pool_item = safe_call(f"{prefix}.GetMediaPoolItem", lambda: item.GetMediaPoolItem(), errors)

    media_pool: dict[str, Any] | None = None
    if media_pool_item:
        media_pool = {
            "name": safe_call(
                f"{prefix}.MediaPoolItem.GetName",
                lambda: media_pool_item.GetName(),
                errors,
            ),
            "unique_id": safe_call(
                f"{prefix}.MediaPoolItem.GetUniqueId",
                lambda: media_pool_item.GetUniqueId(),
                errors,
            ),
            "clip_properties": json_safe(
                safe_call(
                    f"{prefix}.MediaPoolItem.GetClipProperty",
                    lambda: media_pool_item.GetClipProperty(),
                    errors,
                )
            ),
        }

    fusion_comps: list[dict[str, Any]] = []
    for comp_index in range(1, int(fusion_count) + 1):
        comp = safe_call(
            f"{prefix}.GetFusionCompByIndex({comp_index})",
            lambda index=comp_index: item.GetFusionCompByIndex(index),
            errors,
        )
        if comp:
            fusion_comps.append(probe_fusion_comp(comp, comp_index, errors))

    last_display_frame = None
    if isinstance(end, (int, float)):
        last_display_frame = end - 1

    return {
        "track_index": track_index,
        "track_name": track_name,
        "item_index_on_track": item_index,
        "name": name,
        "type": item_type,
        "start_frame": start,
        "end_frame_exclusive": end,
        "last_display_frame": last_display_frame,
        "duration_frames": duration,
        "unique_id": unique_id,
        "looks_like_title_candidate": looks_text_related(name, item_type) or bool(fusion_count),
        "properties": json_safe(properties),
        "media_pool_item": media_pool,
        "fusion_comp_count": fusion_count,
        "fusion_comp_names": json_safe(fusion_names),
        "fusion_comps": fusion_comps,
        "methods": public_methods(item),
    }


def get_resolve() -> Any:
    existing = globals().get("resolve")
    if existing and hasattr(existing, "GetProjectManager"):
        return existing

    import DaVinciResolveScript as dvr_script

    return dvr_script.scriptapp("Resolve")


def run_probe() -> Path:
    errors: list[dict[str, str]] = []
    resolve_app = get_resolve()
    if not resolve_app:
        raise RuntimeError(
            "无法连接 Resolve。免费版请从 Resolve 内部 Python 控制台运行本脚本，"
            "不要从 VS Code 终端直接运行。"
        )

    project_manager = safe_call("Resolve.GetProjectManager", resolve_app.GetProjectManager, errors)
    project = safe_call("ProjectManager.GetCurrentProject", project_manager.GetCurrentProject, errors) if project_manager else None
    timeline = safe_call("Project.GetCurrentTimeline", project.GetCurrentTimeline, errors) if project else None

    if not project:
        raise RuntimeError("Resolve 当前没有打开项目。")
    if not timeline:
        raise RuntimeError("Resolve 当前没有打开时间线。")

    version = safe_call("Resolve.GetVersionString", resolve_app.GetVersionString, errors)
    project_name = safe_call("Project.GetName", project.GetName, errors)
    project_id = safe_call("Project.GetUniqueId", project.GetUniqueId, errors)
    timeline_name = safe_call("Timeline.GetName", timeline.GetName, errors)
    timeline_id = safe_call("Timeline.GetUniqueId", timeline.GetUniqueId, errors)
    timeline_settings = safe_call("Timeline.GetSettings", timeline.GetSettings, errors) or {}
    track_count = safe_call("Timeline.GetTrackCount(video)", lambda: timeline.GetTrackCount("video"), errors) or 0

    items: list[dict[str, Any]] = []
    tracks: list[dict[str, Any]] = []
    for track_index in range(1, int(track_count) + 1):
        track_name = safe_call(
            f"Timeline.GetTrackName(video, {track_index})",
            lambda index=track_index: timeline.GetTrackName("video", index),
            errors,
        ) or f"V{track_index}"
        track_items = safe_call(
            f"Timeline.GetItemListInTrack(video, {track_index})",
            lambda index=track_index: timeline.GetItemListInTrack("video", index),
            errors,
        ) or []
        tracks.append({"track_index": track_index, "track_name": track_name, "item_count": len(track_items)})
        for item_index, item in enumerate(track_items, start=1):
            items.append(probe_timeline_item(item, track_index, track_name, item_index, errors))

    report = {
        "probe": {
            "mode": "read-only",
            "created_at": datetime.now().astimezone().isoformat(timespec="seconds"),
            "script": str(Path(__file__).resolve()),
        },
        "resolve": {"version": version},
        "project": {"name": project_name, "unique_id": project_id},
        "timeline": {
            "name": timeline_name,
            "unique_id": timeline_id,
            "start_frame": safe_call("Timeline.GetStartFrame", timeline.GetStartFrame, errors),
            "end_frame": safe_call("Timeline.GetEndFrame", timeline.GetEndFrame, errors),
            "start_timecode": safe_call("Timeline.GetStartTimecode", timeline.GetStartTimecode, errors),
            "settings": json_safe(timeline_settings),
        },
        "tracks": tracks,
        "items": items,
        "summary": {
            "video_track_count": int(track_count),
            "timeline_item_count": len(items),
            "title_candidate_count": sum(1 for item in items if item["looks_like_title_candidate"]),
            "fusion_item_count": sum(1 for item in items if item["fusion_comp_count"]),
            "error_count": len(errors),
        },
        "errors": errors,
    }

    REPORTS_DIR.mkdir(parents=True, exist_ok=True)
    timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    report_path = REPORTS_DIR / f"resolve-probe-{timestamp}.json"
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

    print("\nDaVinci Subtitle Tool — 只读扫描完成")
    print(f"Resolve: {version}")
    print(f"项目: {project_name}")
    print(f"时间线: {timeline_name}")
    print(f"视频轨: {track_count}")
    print(f"时间线片段: {len(items)}")
    print(f"可能的标题片段: {report['summary']['title_candidate_count']}")
    print(f"Fusion 片段: {report['summary']['fusion_item_count']}")
    print(f"读取错误: {len(errors)}")
    print(f"报告: {report_path}")
    return report_path


if __name__ == "__main__" or globals().get("__name__") == "builtins":
    try:
        run_probe()
    except Exception:
        print("\nDaVinci Subtitle Tool — 扫描失败")
        traceback.print_exc()

