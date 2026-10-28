import fs from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { Workbook, SpreadsheetFile } from "@oai/artifact-tool";

const workDir = path.dirname(fileURLToPath(import.meta.url));
const data = JSON.parse(await fs.readFile(path.join(workDir, "current_textplus_items.json"), "utf8"));
const outputPath = "/Users/airirdium/Documents/Codex/2026-10-23/referenced-chatgpt-conversation-this-is-an/outputs/2649A_TextPlus字幕导出_2026-10-26.xlsx";
const previewPath = path.join(workDir, "rendered", "2649A_TextPlus字幕导出_预览.png");

function framesToTimecode(frame) {
  const fps = data.frameRate;
  const hour = Math.floor(frame / (fps * 3600));
  const minute = Math.floor(frame / (fps * 60)) % 60;
  const second = Math.floor(frame / fps) % 60;
  const withinSecond = frame % fps;
  return [hour, minute, second, withinSecond].map((value) => String(value).padStart(2, "0")).join(":");
}

const rows = data.items
  .map((item) => ({ ...item, lastDisplayFrame: item.endFrame - 1 }))
  .sort((a, b) => a.startFrame - b.startFrame || a.trackIndex - b.trackIndex || a.endFrame - b.endFrame || a.nativeUniqueId.localeCompare(b.nativeUniqueId));
rows.forEach((row, index) => { row.id = `SUB-${String(index + 1).padStart(4, "0")}`; });

const workbook = Workbook.create();
const main = workbook.worksheets.add("字幕导出");
const check = workbook.worksheets.add("校验信息");
const mainValues = [
  ["ID", "轨道", "入点", "出点", "英文原文"],
  ...rows.map((row) => [row.id, `V${row.trackIndex}`, framesToTimecode(row.startFrame), framesToTimecode(row.lastDisplayFrame), row.textBefore]),
];
main.getRange(`A1:E${mainValues.length}`).values = mainValues;
main.showGridLines = false;
main.freezePanes.freezeRows(1);
main.getRange(`A1:E${mainValues.length}`).format.font = { name: "Arial", size: 11, color: "#1F2328" };
main.getRange("A1:E1").format = {
  fill: "#F3F4F6", font: { name: "Arial", size: 12, bold: true, color: "#111827" },
  verticalAlignment: "center", borders: { bottom: { color: "#D1D5DB", style: "thin" } },
};
main.getRange(`A2:E${mainValues.length}`).format = {
  verticalAlignment: "center", borders: { bottom: { color: "#E5E7EB", style: "thin" } },
};
main.getRange(`A2:D${mainValues.length}`).format.horizontalAlignment = "center";
main.getRange(`E2:E${mainValues.length}`).format.wrapText = true;
main.getRange("A:A").format.columnWidth = 15;
main.getRange("B:B").format.columnWidth = 9;
main.getRange("C:D").format.columnWidth = 17;
main.getRange("E:E").format.columnWidth = 65;
main.getRange("1:1").format.rowHeight = 30;
main.getRange(`2:${mainValues.length}`).format.rowHeight = 36;
rows.forEach((row, index) => {
  const lines = row.textBefore.split("\n");
  const visualLines = lines.reduce((count, line) => count + Math.max(1, Math.ceil(line.length / 75)), 0);
  if (visualLines > 1) main.getRange(`${index + 2}:${index + 2}`).format.rowHeight = Math.min(170, 22 * visualLines + 12);
});
main.tabColor = "#2563EB";

const checkValues = [
  ["ID", "Resolve片段ID", "轨道", "入点帧", "出点边界帧", "最后显示帧", "时长帧", "说明"],
  ...rows.map((row) => [row.id, row.nativeUniqueId, `V${row.trackIndex}`, row.startFrame, row.endFrame, row.lastDisplayFrame, row.durationFrames, ""]),
  [],
  ["项目", data.projectName],
  ["时间线", data.timelineName],
  ["时间线ID", data.timelineUniqueId],
  ["帧率", data.frameRate],
  ["出点定义", "首页的出点是最后显示帧；出点边界帧是下一帧，不属于该片段。"],
  ["导出范围", "仅含 Text+；普通“文本”未导出。"],
];
check.getRange(`A1:H${checkValues.length}`).values = checkValues;
check.showGridLines = false;
check.freezePanes.freezeRows(1);
check.getRange(`A1:H${checkValues.length}`).format.font = { name: "Arial", size: 10, color: "#374151" };
check.getRange("A1:H1").format = { fill: "#E5E7EB", font: { name: "Arial", size: 10, bold: true, color: "#111827" } };
check.getRange("A:A").format.columnWidth = 16;
check.getRange("B:B").format.columnWidth = 40;
check.getRange("C:G").format.columnWidth = 18;
check.getRange("H:H").format.columnWidth = 60;
check.tabColor = "#9CA3AF";

const inspection = await workbook.inspect({ kind: "table", range: "字幕导出!A1:E12", include: "values,formulas", tableMaxRows: 12, tableMaxCols: 5 });
await fs.mkdir(path.dirname(outputPath), { recursive: true });
await fs.mkdir(path.dirname(previewPath), { recursive: true });
const preview = await workbook.render({ sheetName: "字幕导出", range: "A1:E12", scale: 1.5 });
await fs.writeFile(previewPath, new Uint8Array(await preview.arrayBuffer()));
const output = await SpreadsheetFile.exportXlsx(workbook);
await output.save(outputPath);
console.log(JSON.stringify({ outputPath, previewPath, rows: rows.length, inspection: inspection.ndjson }, null, 2));
