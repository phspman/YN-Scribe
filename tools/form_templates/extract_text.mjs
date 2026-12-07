// Lists text runs (page, x, y in PDF points from the bottom-left, font size, text)
// from the Chrome-printed NAVPERS reference PDFs. Glyph IDs map to ASCII as
// gid + 29 in the embedded fonts. Usage: node extract_text.mjs file.pdf
import { readFileSync } from "node:fs";
import { PDFArray, PDFDocument, decodePDFRawStream } from "pdf-lib";

export async function extractRuns(bytes) {
  const doc = await PDFDocument.load(bytes);
  const runs = [];
  for (const [pi, page] of doc.getPages().entries()) {
    const contents = page.node.Contents();
    const streams = contents instanceof PDFArray ? contents.asArray().map((r) => doc.context.lookup(r)) : [contents];
    let ops = "";
    for (const s of streams) ops += Buffer.from(decodePDFRawStream(s).decode()).toString("latin1") + "\n";
    const height = page.getSize().height;
    let size = 0;
    const re = /\/F\d+ ([\d.]+) Tf|1 0 [\d.-]+ -1 ([\d.-]+) ([\d.-]+) Tm|\[((?:<[0-9A-Fa-f]*>|-?[\d.]+)*)\] TJ/g;
    let m, x = 0, y = 0;
    while ((m = re.exec(ops))) {
      if (m[1]) size = Number(m[1]) * 0.75;
      else if (m[2]) { x = Number(m[2]) * 0.75; y = height - Number(m[3]) * 0.75; }
      else {
        const text = [...m[4].matchAll(/<([0-9A-Fa-f]*)>/g)]
          .map((g) => g[1].match(/.{4}/g)?.map((h) => String.fromCharCode(parseInt(h, 16) + 29)).join("") ?? "")
          .join("");
        runs.push({ page: pi + 1, x: +x.toFixed(1), y: +y.toFixed(1), size: +size.toFixed(1), text, start: m.index, end: m.index + m[0].length });
      }
    }
  }
  return runs;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const runs = await extractRuns(readFileSync(process.argv[2]));
  for (const r of runs) console.log(`p${r.page} ${r.x},${r.y} ${r.size}pt ${r.text}`);
}
