// Opening and saving files on the user's own disk or share drive.
//
// In Edge and Chrome the File System Access API lets "Save" write straight back
// to the file that was opened. Other browsers fall back to a file picker for
// opening and a download for saving. Nothing is ever sent over the network.

import { ungzip } from "pako";
import navfit98aTemplate from "@ynscribe/core/forms/navfit98a-empty.accdb.gz?base64";
import {
  LEGACY_EXTENSIONS,
  YNSCRIBE_EXTENSION,
  YNSCRIBE_MIME,
  exportAccDB,
  parseDocument,
  readAccDBFile,
  serializeDocument,
  type AccDBExportResult,
  type AccDBImportResult,
  type YNScribeDocument,
} from "@ynscribe/core";

// Minimal typings for the File System Access API (not yet in TypeScript's DOM lib).
interface FilePickerType {
  description: string;
  accept: Record<string, string[]>;
}
interface WritableFileStream {
  write(data: Blob | string): Promise<void>;
  close(): Promise<void>;
}
export interface FileHandle {
  readonly name: string;
  getFile(): Promise<File>;
  createWritable(): Promise<WritableFileStream>;
}
interface FileSystemAccessWindow {
  showOpenFilePicker(options: { types: FilePickerType[]; excludeAcceptAllOption?: boolean; id?: string }): Promise<FileHandle[]>;
  showSaveFilePicker(options: { types: FilePickerType[]; suggestedName?: string; id?: string }): Promise<FileHandle>;
}

/** Opens current and pre-rename files; saves only the current extension. */
const OPEN_TYPE: FilePickerType = {
  description: "YN Scribe file",
  accept: { [YNSCRIBE_MIME]: [YNSCRIBE_EXTENSION, ...LEGACY_EXTENSIONS] },
};
const SAVE_TYPE: FilePickerType = {
  description: "YN Scribe file",
  accept: { [YNSCRIBE_MIME]: [YNSCRIBE_EXTENSION] },
};
const ACCDB_MIME = "application/x-msaccess";
const ACCDB_TYPE: FilePickerType = {
  description: "NAVFIT98A database",
  accept: { [ACCDB_MIME]: [".accdb", ".mdb"] },
};
const ACCDB_EXPORT_TYPE: FilePickerType = {
  description: "NAVFIT98A database",
  accept: { [ACCDB_MIME]: [".accdb"] },
};

function fsAccess(): FileSystemAccessWindow | null {
  const w = window as unknown as Partial<FileSystemAccessWindow>;
  return typeof w.showOpenFilePicker === "function" && typeof w.showSaveFilePicker === "function"
    ? (w as FileSystemAccessWindow)
    : null;
}

/** True when Save can write back to the opened file (Edge/Chrome). */
export const canSaveInPlace = (): boolean => fsAccess() !== null;

const isAbort = (e: unknown) => e instanceof DOMException && e.name === "AbortError";

/** Classic `<input type=file>` picker, for browsers without the File System Access API. */
function pickWithInput(accept: string): Promise<File | null> {
  return new Promise((resolve) => {
    const input = document.createElement("input");
    input.type = "file";
    input.accept = accept;
    input.addEventListener("change", () => resolve(input.files?.[0] ?? null), { once: true });
    input.addEventListener("cancel", () => resolve(null), { once: true });
    input.click();
  });
}

async function pickFile(type: FilePickerType, id: string): Promise<{ file: File; handle: FileHandle | null } | null> {
  const api = fsAccess();
  if (api) {
    try {
      const [handle] = await api.showOpenFilePicker({ types: [type], id });
      return handle ? { file: await handle.getFile(), handle } : null;
    } catch (e) {
      if (isAbort(e)) return null;
      throw e;
    }
  }
  const file = await pickWithInput(Object.values(type.accept).flat().join(","));
  return file ? { file, handle: null } : null;
}

export interface OpenedDocument {
  doc: YNScribeDocument;
  name: string;
  handle: FileHandle | null;
}

export async function openDocumentFile(): Promise<OpenedDocument | null> {
  const picked = await pickFile(OPEN_TYPE, "ynscribe-docs");
  if (!picked) return null;
  return { doc: parseDocument(await picked.file.text()), name: picked.file.name, handle: picked.handle };
}

/** Reads a dropped or picked file, whichever kind it is. */
export async function readDroppedFile(file: File): Promise<{ kind: "ynscribe"; doc: YNScribeDocument } | { kind: "accdb"; result: AccDBImportResult }> {
  const lower = file.name.toLowerCase();
  if (lower.endsWith(".accdb") || lower.endsWith(".mdb")) {
    return { kind: "accdb", result: readAccDBFile(new Uint8Array(await file.arrayBuffer()), file.name) };
  }
  return { kind: "ynscribe", doc: parseDocument(await file.text()) };
}

export async function importAccDBFromDisk(): Promise<AccDBImportResult | null> {
  const picked = await pickFile(ACCDB_TYPE, "navfit98a-db");
  if (!picked) return null;
  return readAccDBFile(new Uint8Array(await picked.file.arrayBuffer()), picked.file.name);
}

export interface SaveTarget {
  name: string;
  handle: FileHandle | null;
}

/**
 * Saves the document. With a handle and `saveAs` false it overwrites the
 * opened file; otherwise it asks where to save (or downloads, in browsers
 * without the File System Access API). Returns null if the user cancels.
 */
export async function saveDocumentFile(doc: YNScribeDocument, target: SaveTarget, saveAs: boolean): Promise<SaveTarget | null> {
  const text = serializeDocument(doc);
  const api = fsAccess();
  if (api) {
    let handle = saveAs ? null : target.handle;
    if (!handle) {
      try {
        handle = await api.showSaveFilePicker({ types: [SAVE_TYPE], suggestedName: withExtension(target.name), id: "ynscribe-docs" });
      } catch (e) {
        if (isAbort(e)) return null;
        throw e;
      }
    }
    const writable = await handle.createWritable();
    await writable.write(new Blob([text], { type: YNSCRIBE_MIME }));
    await writable.close();
    return { name: handle.name, handle };
  }

  const name = withExtension(target.name);
  const url = URL.createObjectURL(new Blob([text], { type: YNSCRIBE_MIME }));
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  return { name, handle: null };
}

function withExtension(name: string): string {
  const base = name.replace(/\.(ynscribe|navfit|accdb|mdb|json)$/i, "") || "Untitled";
  return base + YNSCRIBE_EXTENSION;
}

/** The empty NAVFIT98A database built into the page, unpacked. */
function accdbTemplate(): Uint8Array {
  const packed = Uint8Array.from(atob(navfit98aTemplate), (c) => c.charCodeAt(0));
  return ungzip(packed);
}

/**
 * Writes the document's reports to a new NAVFIT98A database and asks where to
 * save it (or downloads it). Returns null if the user cancels.
 */
export async function exportAccDBFile(doc: YNScribeDocument, docName: string): Promise<(AccDBExportResult & { name: string; downloaded: boolean }) | null> {
  const result = exportAccDB(doc, accdbTemplate());
  const name = (docName.replace(/\.(ynscribe|navfit|accdb|mdb|json)$/i, "") || "Untitled") + ".accdb";
  const blob = new Blob([result.bytes as BlobPart], { type: ACCDB_MIME });
  const api = fsAccess();
  if (api) {
    let handle: FileHandle;
    try {
      handle = await api.showSaveFilePicker({ types: [ACCDB_EXPORT_TYPE], suggestedName: name, id: "navfit98a-export" });
    } catch (e) {
      if (isAbort(e)) return null;
      throw e;
    }
    const writable = await handle.createWritable();
    await writable.write(blob);
    await writable.close();
    return { ...result, name: handle.name, downloaded: false };
  }
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  return { ...result, name, downloaded: true };
}
