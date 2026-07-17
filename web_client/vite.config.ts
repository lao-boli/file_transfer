import { defineConfig } from 'vite';
import { resolve } from 'node:path';

export default defineConfig({
  build: {
    outDir: resolve(__dirname, '../assets/web'),
    emptyOutDir: true,
    rollupOptions: {
      output: { entryFileNames: 'app.js', assetFileNames: 'app.css' },
    },
  },
});
