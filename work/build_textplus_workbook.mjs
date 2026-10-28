import fs from "node:fs/promises";
import path from "node:path";
import crypto from "node:crypto";
import { SpreadsheetFile, Workbook } from "@oai/artifact-tool";

const workDir = path.resolve(".");
const dataPath = path.join(workDir, "textplus_items.json");
const outputDir = path.resolve(workDir, "../outputs");
const outputPath = path.join(outputDir, "字幕工具测试-英文_TextPlus字幕翻译总表.xlsx");
const previewDir = path.join(workDir, "rendered");
const previewPath = path.join(previewDir, "TextPlus字幕翻译.png");

function timecodeToFrames(timecode, frameRate) {
  const match = String(timecode).match(/^(\d{2}):(\d{2}):(\d{2}):(\d{2})$/);
  if (!match) throw new Error(`无法解析时间码: ${timecode}`);
  const [, hours, minutes, seconds, frames] = match.map(Number);
  return (((hours * 60 + minutes) * 60 + seconds) * frameRate) + frames;
}

function framesToTimecode(relativeFrame, frameRate, startTimecode) {
  const totalFrames = timecodeToFrames(startTimecode, frameRate) + relativeFrame;
  const framesPerHour = frameRate * 3600;
  const framesPerMinute = frameRate * 60;
  const hours = Math.floor(totalFrames / framesPerHour) % 24;
  const afterHours = totalFrames % framesPerHour;
  const minutes = Math.floor(afterHours / framesPerMinute);
  const afterMinutes = afterHours % framesPerMinute;
  const seconds = Math.floor(afterMinutes / frameRate);
  const frames = afterMinutes % frameRate;
  return [hours, minutes, seconds, frames]
    .map((value) => String(value).padStart(2, "0"))
    .join(":");
}

const data = JSON.parse(await fs.readFile(dataPath, "utf8"));
if (!Number.isInteger(data.frameRate) || data.frameRate <= 0) {
  throw new Error(`当前测试只支持整数帧率，实际值为 ${data.frameRate}`);
}

const rows = data.items
  .map((item) => ({
    ...item,
    lastDisplayFrame: item.endFrame - 1,
  }))
  .sort((left, right) =>
    left.startFrame - right.startFrame
    || left.trackIndex - right.trackIndex
    || left.endFrame - right.endFrame
    || left.nativeUniqueId.localeCompare(right.nativeUniqueId)
  );

rows.forEach((row, index) => {
  row.id = `SUB-${String(index + 1).padStart(4, "0")}`;
  row.track = `V${row.trackIndex}`;
  row.inTimecode = framesToTimecode(
    row.startFrame - data.timelineStartFrame,
    data.frameRate,
    data.timelineStartTimecode,
  );
  row.outTimecode = framesToTimecode(
    row.endFrame - data.timelineStartFrame,
    data.frameRate,
    data.timelineStartTimecode,
  );
  row.matchKey = crypto
    .createHash("sha256")
    .update(`${data.timelineName}\u0000${row.trackIndex}\u0000${row.startFrame}\u0000${row.endFrame}\u0000${row.textBefore}`)
    .digest("hex");
});

const workbook = Workbook.create();
const main = workbook.worksheets.add("字幕翻译");
const technical = workbook.worksheets.add("技术校验（勿编辑）");
const fontFamily = "Arial";

const mainValues = [
  ["ID", "轨道", "入点", "出点", "英文原文"],
  ...rows.map((row) => [row.id, row.track, row.inTimecode, row.outTimecode, row.textBefore]),
];
main.getRange(`A1:E${mainValues.length}`).values = mainValues;
main.showGridLines = false;
main.freezePanes.freezeRows(1);
main.getRange(`A1:E${mainValues.length}`).format.font = {
  name: fontFamily,
  size: 12,
  color: "#1F2328",
};
main.getRange("A1:E1").format = {
  fill: "#FFFFFF",
  font: { name: fontFamily, size: 13, bold: true, color: "#111827" },
  horizontalAlignment: "center",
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
main.getRange("C:D").format.columnWidth = 18;
main.getRange("E:E").format.columnWidth = 56;
main.getRange("1:1").format.rowHeight = 28;
main.getRange(`2:${mainValues.length}`).format.rowHeight = 34;
const multilineRow = rows.findIndex((row) => row.textBefore.includes("\n"));
if (multilineRow >= 0) main.getRange(`${multilineRow + 2}:${multilineRow + 2}`).format.rowHeight = 52;
main.tabColor = "#2563EB";

const technicalValues = [
  ["ID", "Resolve内部唯一ID", "轨道序号", "轨道名称", "入点帧", "出点边界帧", "最后显示帧", "时长帧", "英文原文", "写入后文字", "写入状态", "匹配键(SHA-256)"],
  ...rows.map((row) => [
    row.id,
    row.nativeUniqueId,
    row.trackIndex,
    row.trackName,
    row.startFrame,
    row.endFrame,
    row.lastDisplayFrame,
    row.durationFrames,
    row.textBefore,
    row.textAfter,
    row.writeStatus,
    row.matchKey,
  ]),
  [],
  ["导出信息"],
  ["Resolve版本", data.resolveVersion],
  ["项目", data.projectName],
  ["时间线", data.timelineName],
  ["帧率", data.frameRate],
  ["时间线起始时间码", data.timelineStartTimecode],
  ["出点定义", "出点边界帧不属于标题显示范围；最后显示帧 = 出点边界帧 - 1"],
  ["写入测试", `${rows.filter((row) => row.writeStatus === "success").length}/${rows.length} 条成功，句尾已添加 +`],
];
technical.getRange(`A1:L${technicalValues.length}`).values = technicalValues;
technical.showGridLines = false;
technical.freezePanes.freezeRows(1);
technical.getRange(`A1:L${technicalValues.length}`).format.font = {
  name: fontFamily,
  size: 10,
  color: "#374151",
};
technical.getRange("A1:L1").format = {
  fill: "#E5E7EB",
  font: { name: fontFamily, size: 10, bold: true, color: "#111827" },
  horizontalAlignment: "center",
  verticalAlignment: "center",
};
technical.getRange(`A1:L${technicalValues.length}`).format.wrapText = true;
technical.getRange("A:L").format.autofitColumns();
technical.getRange("B:B").format.columnWidth = 38;
technical.getRange("I:J").format.columnWidth = 48;
technical.getRange("L:L").format.columnWidth = 68;
technical.tabColor = "#9CA3AF";

workbook.recalculate();

const inspection = await workbook.inspect({
  kind: "table",
  range: `字幕翻译!A1:E${mainValues.length}`,
  include: "values,formulas",
  tableMaxRows: 20,
  tableMaxCols: 8,
});
const errors = await workbook.inspect({
  kind: "match",
  searchTerm: "#REF!|#DIV/0!|#VALUE!|#NAME\\?|#N/A|#NUM!|#NULL!|#SPILL!|#CALC!",
  options: { useRegex: true, maxResults: 100 },
  summary: "final formula error scan",
});

await fs.mkdir(outputDir, { recursive: true });
await fs.mkdir(previewDir, { recursive: true });
const preview = await workbook.render({
  sheetName: "字幕翻译",
  range: `A1:E${mainValues.length}`,
  scale: 2,
});
await fs.writeFile(previewPath, new Uint8Array(await preview.arrayBuffer()));

const output = await SpreadsheetFile.exportXlsx(workbook);
await output.save(outputPath);

console.log(JSON.stringify({
  outputPath,
  previewPath,
  rowCount: rows.length,
  writeSuccessCount: rows.filter((row) => row.writeStatus === "success").length,
  inspection: inspection.ndjson,
  errors: errors.ndjson,
}, null, 2));
