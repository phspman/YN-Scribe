// Makes blank NAVPERS templates from the reference PDFs by deleting the sample
// values NAVFIT98A printed on them (all text after each page's footer).
// Usage: node make_blank.mjs  (reads samples/pdf, writes packages/core/forms)
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { PDFArray, PDFDict, PDFDocument, PDFName, PDFRef, PDFStream, decodePDFRawStream } from "pdf-lib";

const root = fileURLToPath(new URL("../../", import.meta.url));

/**
 * Deletes every object the document no longer refers to: the reference prints'
 * old document info (it names whoever printed them) and the replaced page contents.
 * pdf-lib would otherwise still write them out.
 */
function dropUnreachable(doc) {
  const keep = new Set();
  const visit = (obj) => {
    if (obj instanceof PDFRef) {
      if (keep.has(obj.tag)) return;
      keep.add(obj.tag);
      visit(doc.context.lookup(obj));
    } else if (obj instanceof PDFDict) {
      for (const v of obj.values()) visit(v);
    } else if (obj instanceof PDFArray) {
      for (const v of obj.asArray()) visit(v);
    } else if (obj instanceof PDFStream) {
      visit(obj.dict);
    }
  };
  visit(doc.context.trailerInfo.Root);
  visit(doc.context.trailerInfo.Info);
  for (const [ref] of doc.context.enumerateIndirectObjects()) {
    if (!keep.has(ref.tag)) doc.context.delete(ref);
  }
}
const forms = { "Officer-FITREP": "fitrep", "Enlisted-Eval": "eval", "Chief-Eval": "chiefeval" };

for (const [src, out] of Object.entries(forms)) {
  const doc = await PDFDocument.load(readFileSync(`${root}samples/pdf/${src}-NAVPERS-reference.pdf`));
  let removed = 0;
  for (const page of doc.getPages()) {
    const c = page.node.Contents();
    const streams = c instanceof PDFArray ? c.asArray().map((r) => doc.context.lookup(r)) : [c];
    let ops = streams.map((s) => Buffer.from(decodePDFRawStream(s).decode()).toString("latin1")).join("\n");
    // NAVFIT98A printed its values after the form itself: every text block that
    // follows the page footer ("NAVPERS … CUI When Filled In") is a sample value.
    const decode = (block) =>
      [...block.matchAll(/<([0-9A-Fa-f]*)>/g)]
        .map((g) => g[1].match(/.{4}/g)?.map((h) => String.fromCharCode(parseInt(h, 16) + 29)).join("") ?? "")
        .join("");
    const blocks = [...ops.matchAll(/BT\s[\s\S]*?ET/g)];
    const footer = blocks.findLastIndex((b) => /CUI When Filled In/.test(decode(b[0])));
    if (footer < 0) throw new Error(`${src}: page footer not found`);
    for (const b of blocks.slice(footer + 1).reverse()) {
      ops = ops.slice(0, b.index) + ops.slice(b.index + b[0].length);
      removed++;
    }
    const stream = doc.context.flateStream(Buffer.from(ops, "latin1"));
    page.node.set(PDFName.of("Contents"), doc.context.register(stream));
  }
  // Start a fresh document info dictionary: the reference prints carry the author's name.
  doc.context.trailerInfo.Info = doc.context.register(doc.context.obj({}));
  doc.catalog.delete(PDFName.of("Metadata"));
  doc.setProducer("YN Scribe");
  doc.setCreator("YN Scribe");
  dropUnreachable(doc);
  writeFileSync(`${root}packages/core/forms/${out}.pdf`, await doc.save({ useObjectStreams: true, updateFieldAppearances: false }));
  console.log(out, "removed", removed);
}

// The summary letter (NAVPERS 1610/1 REV 09-2024) is a blank NAVFIT98A print:
// it carries NAVFIT98A's name and version and an empty "Page n of 0", which
// NAVFIT98A prints for itself. Keep the "Created:" label, drop what follows it.
{
  const doc = await PDFDocument.load(readFileSync(`${root}samples/pdf/Summary-Letter-NAVPERS-reference.pdf`));
  const decode = (block) =>
    [...block.matchAll(/<([0-9A-Fa-f]*)>/g)]
      .map((g) => g[1].match(/.{4}/g)?.map((h) => String.fromCharCode(parseInt(h, 16) + 29)).join("") ?? "")
      .join("");
  let removed = 0;
  for (const page of doc.getPages()) {
    const c = page.node.Contents();
    const streams = c instanceof PDFArray ? c.asArray().map((r) => doc.context.lookup(r)) : [c];
    let ops = streams.map((s) => Buffer.from(decodePDFRawStream(s).decode()).toString("latin1")).join("\n");
    for (const b of [...ops.matchAll(/BT\s[\s\S]*?ET/g)].reverse()) {
      const text = decode(b[0]);
      let next = b[0];
      if (/^(Created by:|Version:|Page\s)/.test(text)) next = "";
      else if (text.startsWith("Created:")) next = b[0].replace(/(<001D>)-?[\d.]+[\s\S]*?\]\s*TJ/, "$1] TJ");
      if (next === b[0]) continue;
      ops = ops.slice(0, b.index) + next + ops.slice(b.index + b[0].length);
      removed++;
    }
    const stream = doc.context.flateStream(Buffer.from(ops, "latin1"));
    page.node.set(PDFName.of("Contents"), doc.context.register(stream));
  }
  if (removed !== 4) throw new Error(`summary letter: expected to change 4 text blocks, changed ${removed}`);
  doc.context.trailerInfo.Info = doc.context.register(doc.context.obj({}));
  doc.catalog.delete(PDFName.of("Metadata"));
  doc.setProducer("YN Scribe");
  doc.setCreator("YN Scribe");
  dropUnreachable(doc);
  writeFileSync(`${root}packages/core/forms/summary-letter.pdf`, await doc.save({ useObjectStreams: true, updateFieldAppearances: false }));
  console.log("summary-letter changed", removed);
}
