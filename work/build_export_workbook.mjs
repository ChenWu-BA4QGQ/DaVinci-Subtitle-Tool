import fs from "node:fs/promises";
import path from "node:path";
import crypto from "node:crypto";
import { xml2js } from "xml-js";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

function reportFatal(kind, error) {
  const message = error instanceof Error ? error.message : String(error);
  const stack = error instanceof Error ? error.stack?.split("\n").slice(0, 8).join("\n") : "";
  console.error(`${kind}: ${message}`);
  if (stack) console.error(stack);
  process.exit(1);
}
process.on("uncaughtException", (error) => reportFatal("UNCAUGHT", error));
process.on("unhandledRejection", (error) => reportFatal("REJECTION", error));

const workDir = path.resolve(".");
const xmlPath = path.join(workDir, "current_timeline.fcpxml");
const nativeItemsPath = path.join(workDir, "native_items.json");
const outputDir = path.resolve(workDir, "../outputs");
const outputPath = path.join(outputDir, "字幕工具测试-英文_字幕翻译总表.xlsx");
const mainPreviewPath = path.join(workDir, "rendered", "字幕翻译.png");
const technicalPreviewPath = path.join(workDir, "rendered", "技术校验.png");

function parseRationalSeconds(value) {
  const match = String(value).match(/^(-?\d+)(?:\/(\d+))?s$/);
  if (!match) throw new Error(`无法解析时间值: ${value}`);
  return Number(match[1]) / Number(match[2] || 1);
}

function childElements(node, name) {
  return (node.elements || []).filter((child) => child.type === "element" && (!name || child.name === name));
}

function firstDescendant(node, name) {
  if (!node || node.type !== "element") return null;
  if (node.name === name) return node;
  for (const child of node.elements || []) {
    const result = firstDescendant(child, name);
    if (result) return result;
  }
  return null;
}

function collectText(node) {
  let result = "";
  for (const child of node?.elements || []) {
    if (child.type === "text" || child.type === "cdata") result += child.text || child.cdata || "";
    else if (child.type === "element") result += collectText(child);
  }
  return result;
}

function allElements(node, name, result = []) {
  if (node?.type === "element" && node.name === name) result.push(node);
  for (const child of node?.elements || []) allElements(child, name, result);
  return result;
}

function parseTimelineXml(xml) {
  const document = xml2js(xml, { compact: false, alwaysChildren: true });
  const root = document.elements.find((element) => element.type === "element" && element.name === "fcpxml");
  const sequence = firstDescendant(root, "sequence");
  if (!sequence) throw new Error("FCPXML 中没有 sequence。");

  const formatById = new Map();
  for (const format of allElements(root, "format")) {
    if (format.attributes?.id) formatById.set(format.attributes.id, format.attributes);
  }
  const sequenceFormat = formatById.get(sequence.attributes?.format);
  if (!sequenceFormat?.frameDuration) throw new Error("无法从 FCPXML 读取帧率。");
  const frameDurationSeconds = parseRationalSeconds(sequenceFormat.frameDuration);
  const frameRate = Math.round((1 / frameDurationSeconds) * 1000) / 1000;

  const titles = [];
  function walk(node, inheritedLane = null) {
    if (node?.type !== "element") return;
    const lane = node.attributes?.lane == null ? inheritedLane : Number(node.attributes.lane);
    if (node.name === "title") {
      const textElement = childElements(node, "text")[0] || firstDescendant(node, "text");
      const startFrame = Math.round(parseRationalSeconds(node.attributes.start) / frameDurationSeconds);
      const durationFrames = Math.round(parseRationalSeconds(node.attributes.duration) / frameDurationSeconds);
      if (!Number.isFinite(lane)) throw new Error(`标题缺少可用的轨道 lane: ${collectText(textElement)}`);
      titles.push({
        trackIndex: lane + 1,
        startFrame,
        endFrame: startFrame + durationFrames,
        durationFrames,
        text: collectText(textElement),
      });
    }
    for (const child of node.elements || []) walk(child, lane);
  }
  walk(sequence);
  return { frameRate, titles };
}

function mappingKey(item) {
  return `${item.trackIndex}|${item.startFrame}|${item.endFrame}|${item.durationFrames}`;
}

function timecodeToFrames(timecode, nominalFrameRate) {
  const match = String(timecode).match(/^(\d{2}):(\d{2}):(\d{2}):(\d{2})$/);
  if (!match) throw new Error(`无法解析时间线起始时间码: ${timecode}`);
  const [, hours, minutes, seconds, frames] = match.map(Number);
  return (((hours * 60 + minutes) * 60 + seconds) * nominalFrameRate) + frames;
}

function framesToTimecode(relativeFrame, frameRate, startTimecode) {
  const nominalFrameRate = Math.round(frameRate);
  const totalFrames = timecodeToFrames(startTimecode, nominalFrameRate) + relativeFrame;
  const framesPerHour = nominalFrameRate * 60 * 60;
  const framesPerMinute = nominalFrameRate * 60;
  const hours = Math.floor(totalFrames / framesPerHour) % 24;
  const afterHours = totalFrames % framesPerHour;
  const minutes = Math.floor(afterHours / framesPerMinute);
  const afterMinutes = afterHours % framesPerMinute;
  const seconds = Math.floor(afterMinutes / nominalFrameRate);
  const frames = afterMinutes % nominalFrameRate;
  return [hours, minutes, seconds, frames].map((value) => String(value).padStart(2, "0")).join(":");
}

const [xml, nativeDataText] = await Promise.all([
  fs.readFile(xmlPath, "utf8"),
  fs.readFile(nativeItemsPath, "utf8"),
]);
const nativeData = JSON.parse(nativeDataText);
const parsed = parseTimelineXml(xml);

const nativeByKey = new Map();
for (const item of nativeData.items) {
  const key = mappingKey(item);
  if (nativeByKey.has(key)) throw new Error(`内部数据出现重复匹配键: ${key}`);
  nativeByKey.set(key, item);
}

const rows = parsed.titles.map((title) => {
  const nativeItem = nativeByKey.get(mappingKey(title));
  if (!nativeItem) throw new Error(`FCPXML 标题无法匹配 Resolve 片段: ${mappingKey(title)} ${title.text}`);
  return {
    ...title,
    track: `V${title.trackIndex}`,
    trackName: nativeItem.trackName,
    nativeUniqueId: nativeItem.nativeUniqueId,
  };
});

if (rows.length !== nativeData.items.length) {
  throw new Error(`标题数量不一致: FCPXML=${rows.length}, Resolve=${nativeData.items.length}`);
}

rows.sort((a, b) => a.startFrame - b.startFrame || a.trackIndex - b.trackIndex || a.endFrame - b.endFrame || a.nativeUniqueId.localeCompare(b.nativeUniqueId));
rows.forEach((row, index) => {
  row.id = `SUB-${String(index + 1).padStart(4, "0")}`;
  row.lastDisplayFrame = row.endFrame - 1;
  row.inTimecode = framesToTimecode(row.startFrame, parsed.frameRate, nativeData.timelineStartTimecode);
  row.outTimecode = framesToTimecode(row.endFrame, parsed.frameRate, nativeData.timelineStartTimecode);
  row.matchKey = crypto
    .createHash("sha256")
    .update(`${nativeData.timelineName}\u0000${row.trackIndex}\u0000${row.startFrame}\u0000${row.endFrame}\u0000${row.text}`)
    .digest("hex");
});

const workbook = Workbook.create();
const main = workbook.worksheets.add("字幕翻译");
const technical = workbook.worksheets.add("技术校验（勿编辑）");
const fontFamily = "Arial";

const mainValues = [
  ["ID", "轨道", "入点", "出点", "英文原文"],
  ...rows.map((row) => [row.id, row.track, row.inTimecode, row.outTimecode, row.text]),
];
main.getRange(`A1:E${mainValues.length}`).values = mainValues;
main.showGridLines = false;
main.freezePanes.freezeRows(1);
main.getRange(`A1:E${mainValues.length}`).format.font = { name: fontFamily, size: 12, color: "#1F2328" };
main.getRange("A1:E1").format = {
  fill: "#FFFFFF",
  font: { name: fontFamily, size: 13, bold: true, color: "#111827" },
  verticalAlignment: "center",
  borders: { bottom: { color: "#D1D5DB", style: "thin" } },
};
main.getRange(`A2:E${mainValues.length}`).format = {
  verticalAlignment: "center",
  borders: { bottom: { color: "#E5E7EB", style: "thin" } },
};
main.getRange(`A2:D${mainValues.length}`).format.horizontalAlignment = "center";
main.getRange(`E2:E${mainValues.length}`).format.horizontalAlignment = "left";
main.getRange(`E2:E${mainValues.length}`).format.wrapText = true;
main.getRange("A:A").format.columnWidth = 15;
main.getRange("B:B").format.columnWidth = 10;
main.getRange("C:C").format.columnWidth = 18;
main.getRange("D:D").format.columnWidth = 18;
main.getRange("E:E").format.columnWidth = 48;
main.getRange("1:1").format.rowHeight = 28;
main.getRange(`2:${mainValues.length}`).format.rowHeight = 34;
main.tabColor = "#2563EB";

const technicalValues = [
  ["ID", "Resolve内部唯一ID", "轨道序号", "轨道名称", "入点帧", "出点边界帧", "最后显示帧", "时长帧", "英文原文", "匹配键(SHA-256)"],
  ...rows.map((row) => [
    row.id,
    row.nativeUniqueId,
    row.trackIndex,
    row.trackName,
    row.startFrame,
    row.endFrame,
    row.lastDisplayFrame,
    row.durationFrames,
    row.text,
    row.matchKey,
  ]),
  [],
  ["导出信息"],
  ["Resolve版本", nativeData.resolveVersion],
  ["项目", nativeData.projectName],
  ["时间线", nativeData.timelineName],
  ["帧率", parsed.frameRate],
  ["时间线起始时间码", nativeData.timelineStartTimecode],
  ["出点定义", "出点边界帧不属于标题显示范围；最后显示帧 = 出点边界帧 - 1"],
];
technical.getRange(`A1:J${technicalValues.length}`).values = technicalValues;
technical.showGridLines = false;
technical.freezePanes.freezeRows(1);
technical.getRange(`A1:J${technicalValues.length}`).format.font = { name: fontFamily, size: 10, color: "#374151" };
technical.getRange("A1:J1").format = {
  fill: "#E5E7EB",
  font: { name: fontFamily, size: 10, bold: true, color: "#111827" },
  verticalAlignment: "center",
};
technical.getRange(`A1:J${technicalValues.length}`).format.wrapText = true;
technical.getRange("A:J").format.autofitColumns();
technical.getRange("B:B").format.columnWidth = 38;
technical.getRange("I:I").format.columnWidth = 42;
technical.getRange("J:J").format.columnWidth = 68;
technical.tabColor = "#9CA3AF";

workbook.recalculate();
await fs.mkdir(outputDir, { recursive: true });
await fs.mkdir(path.dirname(mainPreviewPath), { recursive: true });

const mainInspection = await workbook.inspect({
  kind: "region",
  sheetId: "字幕翻译",
  range: `A1:E${mainValues.length}`,
  maxChars: 8000,
});
const errorInspection = await workbook.inspect({
  kind: "match",
  searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A",
  options: { useRegex: true, maxResults: 100 },
  maxChars: 4000,
});

const mainPreview = await workbook.render({ sheetName: "字幕翻译", autoCrop: "all", scale: 1.5, format: "png" });
await fs.writeFile(mainPreviewPath, new Uint8Array(await mainPreview.arrayBuffer()));
const technicalPreview = await workbook.render({ sheetName: "技术校验（勿编辑）", autoCrop: "all", scale: 1, format: "png" });
await fs.writeFile(technicalPreviewPath, new Uint8Array(await technicalPreview.arrayBuffer()));

const xlsx = await SpreadsheetFile.exportXlsx(workbook);
await xlsx.save(outputPath);

console.log(JSON.stringify({
  outputPath,
  mainPreviewPath,
  technicalPreviewPath,
  frameRate: parsed.frameRate,
  rowCount: rows.length,
  mainInspection: mainInspection.ndjson,
  errorInspection: errorInspection.ndjson,
}, null, 2));
