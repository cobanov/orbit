import { defineConfig } from "vite";

export default defineConfig({
  base: "/demo/",
  build: {
    outDir: "../www/demo",
    emptyOutDir: true,
    rollupOptions: {
      input: "demo/index.tsx",
      output: { entryFileNames: "orbit.js", assetFileNames: asset => asset.names[0]?.endsWith(".css") ? "kit/orbit.css" : "assets/[name]-[hash][extname]" },
    },
  },
});
