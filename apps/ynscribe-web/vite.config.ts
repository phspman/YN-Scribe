import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import react from "@vitejs/plugin-react";
import { defineConfig, type Plugin } from "vite";
import { viteSingleFile } from "vite-plugin-singlefile";

const pkg = JSON.parse(readFileSync(new URL("./package.json", import.meta.url), "utf8")) as { version: string };

const mdbEnvironmentStub = fileURLToPath(new URL("./src/mdbEnvironment.ts", import.meta.url));

/**
 * mdb-reader's browser build loads AES/hash libraries (which need Node
 * polyfills) only to open password-protected databases. NAVFIT98A files are
 * not encrypted, so swap that module for a small stub.
 */
function mdbReaderWithoutCrypto(): Plugin {
  return {
    name: "ynscribe:mdb-reader-without-crypto",
    enforce: "pre",
    resolveId(source, importer) {
      if (importer?.includes("mdb-reader") && /environment\/index\.js$/.test(source)) return mdbEnvironmentStub;
      return null;
    },
  };
}

/**
 * `import data from "file?base64"` gives the file's bytes as a base64 string,
 * so the blank NAVPERS forms are built into the page instead of fetched.
 */
function base64Import(): Plugin {
  return {
    name: "ynscribe:base64-import",
    enforce: "pre",
    load(id) {
      if (!id.endsWith("?base64")) return null;
      const file = id.slice(0, -"?base64".length);
      this.addWatchFile(file);
      return `export default ${JSON.stringify(readFileSync(file).toString("base64"))};`;
    },
  };
}

/**
 * The built page may not contact any server: a Content-Security-Policy with
 * `connect-src 'none'` makes the browser block every network request, so
 * report data can only leave through files the user saves. (Dev server
 * excluded: it needs a websocket for hot reload.)
 */
function offlineContentSecurityPolicy(): Plugin {
  const csp = [
    "default-src 'none'",
    "script-src 'unsafe-inline'",
    "style-src 'unsafe-inline'",
    "img-src data: blob:",
    // The PDF preview shows a blob: URL made in the page.
    "frame-src blob:",
    "object-src blob:",
    "font-src data:",
    "connect-src 'none'",
    "form-action 'none'",
    "base-uri 'none'",
  ].join("; ");
  return {
    name: "ynscribe:offline-csp",
    // `vite build --mode e2e` skips the policy so browser tests can load sample files.
    apply: (_config, env) => env.command === "build" && env.mode !== "e2e",
    transformIndexHtml(html) {
      return html.replace("<head>", `<head>\n    <meta http-equiv="Content-Security-Policy" content="${csp}" />`);
    },
  };
}

/** Ship the page as YNScribe.html, the one file users copy and open. */
function outputName(name: string): Plugin {
  return {
    name: "ynscribe:output-name",
    apply: "build",
    enforce: "post",
    generateBundle(_options, bundle) {
      const page = bundle["index.html"];
      if (page) page.fileName = name;
    },
  };
}

export default defineConfig({
  base: "./",
  define: {
    __YNSCRIBE_VERSION__: JSON.stringify(pkg.version),
    __YNSCRIBE_BUILD_DATE__: JSON.stringify(new Date().toISOString().slice(0, 10)),
  },
  // Pre-bundling would bypass the mdb-reader stub above.
  optimizeDeps: { exclude: ["mdb-reader"] },
  plugins: [mdbReaderWithoutCrypto(), base64Import(), react(), viteSingleFile(), offlineContentSecurityPolicy(), outputName("YNScribe.html")],
  build: {
    outDir: "dist",
    target: "es2022",
    // Everything is inlined, so there is nothing to preload; the polyfill would be the page's only fetch().
    modulePreload: { polyfill: false },
    reportCompressedSize: false,
  },
});
