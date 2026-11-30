"""Local companion for Resolve's read-only Text+ timeline export. Python stdlib only."""

import argparse
import base64
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
import zipfile
import zlib
from pathlib import Path
from xml.sax.saxutils import escape


NAME = re.compile(r"^export__(\d+)__(\d+)__(\d{8})__([A-Za-z0-9-]+)__([A-Za-z0-9_-]+)\.drt$")
TEXT = re.compile(rb'StyledText\s*=\s*Input\s*\{\s*Value\s*=\s*"((?:\\.|[^"\\])*)"')


def timecode_frames(value, fps):
    h, m, s, f = (int(value[n:n + 2]) for n in (0, 2, 4, 6))
    if m >= 60 or s >= 60 or f >= fps:
        raise ValueError("时间线起始时间码无效")
    return ((h * 60 + m) * 60 + s) * fps + f


def frame_timecode(frame, fps):
    if frame < 0:
        raise ValueError("发现负数时间码")
    h, remainder = divmod(frame, fps * 3600)
    m, remainder = divmod(remainder, fps * 60)
    s, f = divmod(remainder, fps)
    return f"{h:02d}:{m:02d}:{s:02d}:{f:02d}"


def read_title(comp_hex, clip_id):
    outer = bytes.fromhex(comp_hex)
    content = zlib.decompress(outer[4:])
    marker = b"Compressed = true, }"
    at = content.find(marker)
    if at < 0:
        raise ValueError(f"无法解析片段 {clip_id} 的 Fusion 内容")
    inner = zlib.decompress(content[at + len(marker) + 5:])
    matches = TEXT.findall(inner)
    if len(matches) != 1:
        raise ValueError(f"片段 {clip_id} 的 Text+ 文字节点数量为 {len(matches)}，已停止导出")
    raw = matches[0].decode("utf-8")
    unknown_escape = re.search(r"\\(?!n|\")", raw)
    if unknown_escape:
        raise ValueError(f"片段 {clip_id} 包含尚未支持的文字转义，已停止导出")
    return raw.replace(r'\"', '"').replace(r'\n', '\n')


def read_snapshot(source):
    match = NAME.fullmatch(source.name)
    if not match:
        raise ValueError("快照文件名无效")
    fps, timeline_start, start_tc, _, _ = match.groups()
    fps, timeline_start = int(fps), int(timeline_start)
    if fps <= 0:
        raise ValueError("时间线帧率无效")
    timecode_base = timecode_frames(start_tc, fps)
    with zipfile.ZipFile(source) as archive:
        project_xml = ET.fromstring(archive.read("project.xml").replace(b"::", b"__"))
        timeline_name = project_xml.findtext("ProjectName") or "时间线"
        sequence_file = next(name for name in archive.namelist() if name.startswith("SeqContainer/") and name.endswith(".xml"))
        sequence = ET.fromstring(archive.read(sequence_file).replace(b"::", b"__"))
    tracks = sequence.find(".//VideoTrackVec")
    if tracks is None:
        raise ValueError("快照没有视频轨道")
    rows = []
    for track_index, element in enumerate(tracks, 1):
        track = element.find(".//Sm2TiTrack")
        if track is None:
            continue
        for item in track.find("Items"):
            clip = item[0]
            if clip.tag != "Sm2TiVideoClip":
                continue
            for comp_hex in (node.text for node in clip.findall(".//CompositionBA") if node.text):
                outer = zlib.decompress(bytes.fromhex(comp_hex)[4:])
                if b'TEMPLATE_ID = "Text+"' not in outer:
                    continue
                clip_id = clip.attrib["DbId"]
                text = read_title(comp_hex, clip_id)
                start = int(clip.findtext("Start"))
                duration = int(clip.findtext("Duration"))
                if duration < 1:
                    raise ValueError(f"片段 {clip_id} 的时长无效")
                rows.append({"clip_id": clip_id, "track": track_index, "start": start,
                             "end": start + duration, "text": text})
    if not rows:
        raise ValueError("当前时间线没有可导出的 Text+ 标题")
    ids = [row["clip_id"] for row in rows]
    if len(ids) != len(set(ids)):
        raise ValueError("发现重复的 Resolve 片段 ID，已停止导出")
    rows.sort(key=lambda row: (row["start"], row["track"], row["end"], row["clip_id"]))
    offset = timeline_start if rows[0]["start"] >= timeline_start else 0
    for index, row in enumerate(rows, 1):
        row["id"] = f"SUB-{index:04d}"
        row["in_tc"] = frame_timecode(timecode_base + row["start"] - offset, fps)
        row["out_tc"] = frame_timecode(timecode_base + row["end"] - 1 - offset, fps)
    return timeline_name, fps, timeline_start, start_tc, rows


def xml_text(value):
    return escape(str(value), {'"': '&quot;'})


def cell(ref, value, style=0):
    if isinstance(value, int):
        return f'<c r="{ref}" s="{style}"><v>{value}</v></c>'
    return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t xml:space="preserve">{xml_text(value)}</t></is></c>'


def worksheet(headers, records, widths, wrap_col=None):
    cols = ''.join(f'<col min="{n}" max="{n}" width="{width}" customWidth="1"/>'
                   for n, width in enumerate(widths, 1))
    body = []
    for index, values in enumerate([headers, *records], 1):
        visual_lines = 1
        if wrap_col is not None and index > 1:
            visual_lines = sum(max(1, (len(line) + 74) // 75) for line in str(values[wrap_col]).split('\n'))
        height = 30 if index == 1 else min(170, max(36, 22 * visual_lines + 12))
        cells = ''.join(cell(f'{chr(65 + col)}{index}', value, 1 if index == 1 else (3 if col == wrap_col else 2))
                        for col, value in enumerate(values))
        body.append(f'<row r="{index}" ht="{height}" customHeight="1">{cells}</row>')
    last = f'{chr(64 + len(headers))}{len(records) + 1}'
    return (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
            f'<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            f'<dimension ref="A1:{last}"/>'
            f'<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>'
            f'<sheetFormatPr defaultRowHeight="18"/><cols>{cols}</cols><sheetData>{"".join(body)}</sheetData>'
            f'<autoFilter ref="A1:{last}"/></worksheet>').encode("utf-8")


def write_xlsx(target, timeline_name, fps, timeline_start, start_tc, rows):
    main = [[row["id"], f'V{row["track"]}', row["in_tc"], row["out_tc"], row["text"]] for row in rows]
    check = [[row["id"], row["clip_id"], f'V{row["track"]}', row["start"], row["end"],
              row["end"] - 1, row["end"] - row["start"]] for row in rows]
    check.extend([["时间线", timeline_name, "", "", "", "", ""],
                  ["帧率", fps, "", "", "", "", ""],
                  ["起始帧", timeline_start, "", "", "", "", ""],
                  ["起始时间码", start_tc, "", "", "", "", ""],
                  ["出点说明", "字幕页的出点是最后显示帧；出点边界帧是下一帧。", "", "", "", "", ""]])
    parts = {
        "[Content_Types].xml": '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>',
        "_rels/.rels": '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
        "xl/workbook.xml": '<?xml version="1.0" encoding="UTF-8"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="字幕" sheetId="1" r:id="rId1"/><sheet name="校验信息" sheetId="2" r:id="rId2"/></sheets></workbook>',
        "xl/_rels/workbook.xml.rels": '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
        "xl/styles.xml": '<?xml version="1.0" encoding="UTF-8"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="12"/><name val="Arial"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFF3F4F6"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment horizontal="center" vertical="center"/></xf><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment wrapText="1" vertical="center"/></xf></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>',
        "xl/worksheets/sheet1.xml": worksheet(["ID", "轨道", "入点", "出点", "EN"], main, [15, 9, 17, 17, 65], wrap_col=4),
        "xl/worksheets/sheet2.xml": worksheet(["ID", "Resolve片段ID", "轨道", "入点帧", "出点边界帧", "最后显示帧", "时长帧"], check, [16, 40, 10, 18, 18, 18, 16]),
    }
    target.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(target, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        for name, data in parts.items():
            archive.writestr(name, data)


def selected_folder(source):
    token = NAME.fullmatch(source.name).group(5)
    folder = Path(base64.urlsafe_b64decode(token + "=" * (-len(token) % 4)).decode("utf-8"))
    if not folder.is_dir() or not os.access(folder, os.W_OK):
        raise ValueError(f"文件夹无法写入：{folder}")
    with tempfile.TemporaryFile(dir=folder):
        pass
    return folder


def reveal_path(path):
    try:
        if sys.platform == "darwin":
            subprocess.Popen(["open", str(path)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        elif os.name == "nt":
            os.startfile(str(path))
    except OSError:
        pass


def process_file(source, exports, archive_dir, failures):
    pending = None
    try:
        name, fps, timeline_start, start_tc, rows = read_snapshot(source)
        safe_name = re.sub(r'[\\/:*?"<>|]', "_", name).strip() or "时间线"
        stamp = time.strftime("%Y-%m-%d_%H-%M-%S")
        output = exports / f"{safe_name}_TextPlus字幕_{stamp}.xlsx"
        suffix = 2
        while output.exists():
            output = exports / f"{safe_name}_TextPlus字幕_{stamp}_{suffix}.xlsx"
            suffix += 1
        pending = output.with_suffix(".xlsx.tmp")
        write_xlsx(pending, name, fps, timeline_start, start_tc, rows)
        with zipfile.ZipFile(pending) as check:
            if check.testzip() is not None:
                raise ValueError("Excel 文件校验失败")
        pending.replace(output)
        archive_dir.mkdir(parents=True, exist_ok=True)
        shutil.move(str(source), archive_dir / source.name)
    except Exception as error:
        if pending is not None:
            pending.unlink(missing_ok=True)
        failures.mkdir(parents=True, exist_ok=True)
        note = failures / f"{source.stem}.txt"
        note.write_text(f"Excel 导出失败：{error}\n请重新导出并选择其他文件夹。\n", encoding="utf-8")
        shutil.move(str(source), failures / source.name)
        print(f"导出失败：{error}", file=sys.stderr, flush=True)
        reveal_path(note)
        return

    try:
        (exports / "最近一次导出.txt").write_text(f"已导出 {len(rows)} 条 Text+\n时间线：{name}\nExcel：{output}\n", encoding="utf-8")
    except OSError as error:
        print(f"无法更新导出记录：{error}", file=sys.stderr, flush=True)
    print(f"导出成功：{len(rows)} 条，{output}", flush=True)
    reveal_path(exports)


def wait_for_snapshot(source, timeout=30):
    """Resolve may still be writing when launchd notices the queue entry."""
    deadline = time.monotonic() + timeout
    previous_size = None
    while time.monotonic() < deadline:
        try:
            size = source.stat().st_size
            if size > 0 and size == previous_size and zipfile.is_zipfile(source):
                return
        except PermissionError:
            # Windows may temporarily deny reads while Resolve writes the file.
            size = None
        previous_size = size
        time.sleep(0.2)
    raise ValueError("时间线快照未完成写入，请重新运行插件")


def process_once(root):
    """Drain only the new request queue; no idle polling or login startup."""
    from subtitle_import import process, lua
    requests = root / "requests"
    failures = root / "failures"
    for source in sorted(requests.iterdir()):
        try:
            if not source.is_file() or source.suffix != ".drt":
                raise ValueError("请求文件格式无效")
            wait_for_snapshot(source)
            if source.name.startswith("import__"):
                process(source, root / "responses")
            elif NAME.fullmatch(source.name):
                process_file(source, selected_folder(source), root / "archive", failures)
            else:
                raise ValueError("请求文件名无效")
        except Exception as error:
            if source.name.startswith("import__"):
                response = root / "responses" / source.with_suffix(".setting").name
                response.parent.mkdir(parents=True, exist_ok=True)
                temporary = response.with_suffix(".tmp")
                temporary.write_text("return " + lua({"error": str(error)}), encoding="utf-8")
                temporary.replace(response)
            failures.mkdir(parents=True, exist_ok=True)
            (failures / f"{source.stem}.txt").write_text(str(error), encoding="utf-8")
            if source.exists():
                shutil.move(str(source), failures / source.name)
            print(f"任务失败：{error}", file=sys.stderr, flush=True)
            if source.name.startswith("export__"):
                reveal_path(failures / f"{source.stem}.txt")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, required=True, help="DaVinciSubtitleTool folder under Fusion UserData")
    parser.add_argument("--once", action="store_true", help="Process the on-demand request queue, then exit")
    args = parser.parse_args()
    if args.once:
        process_once(args.root)
        return
    inbox = args.root / "inbox"
    inbox.mkdir(parents=True, exist_ok=True)
    archive_dir = args.root / "archive"
    failures = args.root / "failures"
    sizes = {}
    while True:
        from subtitle_import import process
        for request in inbox.glob("import__*.drt"):
            try:
                if zipfile.is_zipfile(request):
                    process(request)
            except OSError:
                pass
        for source in sorted(inbox.glob("*.drt")):
            if not NAME.fullmatch(source.name):
                continue
            size = source.stat().st_size
            previous_size, stable_count = sizes.get(source, (None, 0))
            stable_count = stable_count + 1 if previous_size == size else 0
            if size > 0 and stable_count >= 2 and zipfile.is_zipfile(source):
                try:
                    process_file(source, selected_folder(source), archive_dir, failures)
                except Exception as error:
                    failures.mkdir(parents=True, exist_ok=True)
                    note = failures / f"{source.stem}.txt"
                    note.write_text(f"Excel 导出失败：{error}\n请重新导出并选择其他文件夹。\n", encoding="utf-8")
                    shutil.move(str(source), failures / source.name)
                    print(f"导出失败：{error}", file=sys.stderr, flush=True)
                    reveal_path(note)
                sizes.pop(source, None)
            else:
                sizes[source] = (size, stable_count)
        time.sleep(1)


if __name__ == "__main__":
    main()
