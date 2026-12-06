import solid from '@solidjs/vite-plugin'
import { defineConfig } from 'vite'

// Vite runs this file in Node; the project has no @types/node dependency.
declare const process: { env: Record<string, string | undefined> }

/**
 * Everything that is not a module or an asset belongs to the Nimony server,
 * exactly like drift's playground: the server renders the shell, Vite serves
 * the entry and the pages.
 */
export default defineConfig({
  plugins: [solid()],
  // One Vite per example can share this project; give each its own cache so
  // concurrent dep optimization does not race on rename.
  cacheDir: `.vite-${process.env.PORT ?? 5173}`,
  server: {
    port: Number(process.env.PORT ?? 5173),
    // Point the dev client at whichever Nimony example is running:
    //   STRATUS_TARGET=http://localhost:18080 pnpm dev
    proxy: {
      // Only the live socket upgrades. A general ws:true would also send
      // Vite's own HMR socket to the app server.
      '/live': {
        target: process.env.STRATUS_TARGET ?? 'http://localhost:8080',
        changeOrigin: true,
        ws: true,
      },
      '^/(?!src|@|node_modules|\\.vite)': {
        target: process.env.STRATUS_TARGET ?? 'http://localhost:8080',
        changeOrigin: true,
      },
    },
  },
  build: {
    outDir: 'dist',
    rollupOptions: {
      input: 'src/views/app.tsx',
      output: {
        entryFileNames: 'assets/app.js',
        chunkFileNames: 'assets/[name].js',
        assetFileNames: 'assets/[name][extname]',
      },
    },
  },
})