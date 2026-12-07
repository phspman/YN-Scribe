// Replacement for mdb-reader's browser `environment` module (see vite.config.ts).
// Keeps decompression; refuses decryption instead of bundling crypto polyfills.
import { inflate } from "pako";
import { Buffer } from "buffer";

const encrypted = (): never => {
  throw new Error(
    "This database is password-protected. NAVFIT98A databases are not encrypted; remove the password in Microsoft Access and try again.",
  );
};

export const environment = {
  inflate: (data: Uint8Array) => Buffer.from(inflate(data)),
  createDecipheriv: encrypted,
  createHash: encrypted,
};
