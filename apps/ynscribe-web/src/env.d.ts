/// <reference types="vite/client" />

/** File bytes as base64, from the ynscribe:base64-import plugin in vite.config.ts. */
declare module "*?base64" {
  const data: string;
  export default data;
}

/** apps/ynscribe-web/package.json version and the build date (YYYY-MM-DD), set in vite.config.ts. */
declare const __YNSCRIBE_VERSION__: string;
declare const __YNSCRIBE_BUILD_DATE__: string;
