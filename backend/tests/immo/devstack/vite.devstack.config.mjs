// backend/tests/immo/devstack/vite.devstack.config.mjs
//
// Vite-Entwicklungsserver für die Entwicklungs-Umgebung: übernimmt die echte vite.config.js unverändert und
// ersetzt nur Port, Cache und die Weiterleitungen (API -> PHP-Entwicklungsserver der Umgebung).
// Aufruf macht devstack.sh; Umgebungsvariablen: DEVSTACK_VITE_PORT, DEVSTACK_API_PORT, DEVSTACK_WORK.
import { resolve } from 'node:path'
import { loadConfigFromFile, mergeConfig } from 'vite'

const repo = resolve(import.meta.dirname, '../../../..')
const loaded = await loadConfigFromFile({ command: 'serve', mode: 'development' }, resolve(repo, 'vite.config.js'))
const api = `http://127.0.0.1:${process.env.DEVSTACK_API_PORT || 8791}`
const nowhere = 'http://127.0.0.1:9'   // SSE und Webhooks gibt es in der Umgebung nicht

export default mergeConfig(loaded.config, {
  root: repo,
  cacheDir: resolve(process.env.DEVSTACK_WORK || '/tmp', 'vite-cache'),
  server: {
    host: '127.0.0.1',
    port: Number(process.env.DEVSTACK_VITE_PORT || 5791),
    strictPort: true,
    proxy: {
      '/api': { target: api, changeOrigin: true },
      '/webhook': { target: nowhere, changeOrigin: true },
      '/sse': { target: nowhere, changeOrigin: true, rewrite: (p) => p.replace(/^\/sse/, '') },
    },
  },
})
