import { defineConfig } from "vite";

// Tauri serves the built files itself; in development it loads Vite's server on a fixed port.
// Relative paths: the same build runs in the Windows app and at orbit.cobanov.dev/app/.
export default defineConfig({
  base: "./",
  clearScreen: false,
  server: { port: 5183, strictPort: true },
  build: { target: "es2022", chunkSizeWarningLimit: 1500 },
});
