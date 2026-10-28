import json
import re
import sys
import xml.etree.ElementTree as ET
import zipfile
import zlib
from pathlib import Path


source = Path(sys.argv[1])
target = Path(sys.argv[2])
with zipfile.ZipFile(source) as archive:
    sequence_name = next(name for name in archive.namelist() if name.startswith("SeqContainer/") and name.endswith(".xml"))
    sequence_xml = archive.read(sequence_name).replace(b"::", b"__")

root = ET.fromstring(sequence_xml)
tracks = root.find(".//VideoTrackVec")
assert tracks is not None
items = []
other_fusion = 0
for track_index, track_element in enumerate(tracks, 1):
    track = track_element.find(".//Sm2TiTrack")
    if track is None:
        continue
    for element in track.find("Items"):
        clip = element[0]
        composition_hex = clip.findtext(".//CompositionBA")
        if not composition_hex:
            continue
        composition = zlib.decompress(bytes.fromhex(composition_hex)[4:])
        marker = b"Compressed = true, }"
        marker_at = composition.find(marker)
        if marker_at < 0:
            other_fusion += 1
            continue
        fusion_text = zlib.decompress(composition[marker_at + len(marker) + 5:])
        if b"TextPlus {" not in fusion_text:
            other_fusion += 1
            continue
        matches = re.findall(rb'StyledText\s*=\s*Input\s*\{\s*Value\s*=\s*"((?:\\.|[^"\\])*)"', fusion_text)
        if len(matches) != 1:
            raise ValueError(f"Text+ content ambiguous: {clip.attrib.get('DbId')}")
        original = matches[0].decode("utf-8")
        text = original.replace(r'\"', '"').replace(r'\n', '\n')
        start = int(clip.findtext("Start"))
        duration = int(clip.findtext("Duration"))
        items.append({
            "nativeUniqueId": clip.attrib["DbId"],
            "trackIndex": track_index,
            "trackName": track.findtext("UserDefinedName") or "",
            "startFrame": start,
            "endFrame": start + duration,
            "durationFrames": duration,
            "textBefore": text,
        })

ids = [item["nativeUniqueId"] for item in items]
assert len(ids) == len(set(ids)), "Duplicate Resolve clip ID"
assert len(items) == 148, f"Expected 148 Text+ clips, found {len(items)}"
target.write_text(json.dumps({
    "projectName": "2649A+B",
    "timelineName": "2649A",
    "timelineUniqueId": "7fdc707c-eab5-4b2d-996e-5d98a9653638",
    "frameRate": 25,
    "timelineStartFrame": 0,
    "timelineStartTimecode": "00:00:00:00",
    "items": items,
}, ensure_ascii=False, indent=2), encoding="utf-8")
print(json.dumps({"textPlusCount": len(items), "otherFusionCount": other_fusion, "multilineCount": sum("\n" in item["textBefore"] for item in items), "output": str(target)}, ensure_ascii=False))
