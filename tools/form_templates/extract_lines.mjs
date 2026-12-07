// Lists the stroked line segments of a Chrome-printed form page in PDF points
// (origin bottom-left). Usage: node extract_lines.mjs file.pdf
import { readFileSync } from "node:fs";
import { PDFArray, PDFDocument, decodePDFRawStream } from "pdf-lib";

export async function extractLines(bytes) {
  const doc = await PDFDocument.load(bytes);
  const out = [];
  for (const [pi, page] of doc.getPages().entries()) {
    const c = page.node.Contents();
    const streams = c instanceof PDFArray ? c.asArray().map((r) => doc.context.lookup(r)) : [c];
    let ops = "";
    for (const s of streams) ops += Buffer.from(decodePDFRawStream(s).decode()).toString("latin1") + "\n";
    const h = page.getSize().height;
    const T = (x, y) => [+(Number(x) * 0.75).toFixed(1), +(h - Number(y) * 0.75).toFixed(1)];
    for (const path of ops.replace(/BT[\s\S]*?ET/g, "").matchAll(/((?:[\d.-]+ [\d.-]+ [ml]\s*)+)S/g)) {
      const pts = [...path[1].matchAll(/([\d.-]+) ([\d.-]+) [ml]/g)].map((p) => T(p[1], p[2]));
      for (let i = 1; i < pts.length; i++) out.push({ page: pi + 1, x1: pts[i - 1][0], y1: pts[i - 1][1], x2: pts[i][0], y2: pts[i][1] });
    }
  }
  return out;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  for (const l of await extractLines(readFileSync(process.argv[2]))) {
    const kind = l.y1 === l.y2 ? "H" : l.x1 === l.x2 ? "V" : "D";
    console.log(`p${l.page} ${kind} ${l.x1},${l.y1} -> ${l.x2},${l.y2}`);
  }
}
