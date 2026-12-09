import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';
import { viteSingleFile } from 'vite-plugin-singlefile';

export default defineConfig({
  plugins: [react(), tailwindcss(), viteSingleFile()],
  build: {
    target: 'es2020',
    assetsInlineLimit: 100000000,
    chunkSizeWarningLimit: 100000000,
    cssCodeSplit: false,
    outDir: 'dist',
    emptyOutDir: true
  },
  server: {
    proxy: {
      '/getBookshelf': 'http://127.0.0.1:1122',
      '/getChapterList': 'http://127.0.0.1:1122',
      '/refreshToc': 'http://127.0.0.1:1122',
      '/getBookContent': 'http://127.0.0.1:1122',
      '/cover': 'http://127.0.0.1:1122',
      '/image': 'http://127.0.0.1:1122',
      '/getReadConfig': 'http://127.0.0.1:1122',
      '/saveReadConfig': 'http://127.0.0.1:1122',
      '/saveBookProgress': 'http://127.0.0.1:1122',
      '/saveBook': 'http://127.0.0.1:1122',
      '/deleteBook': 'http://127.0.0.1:1122',
      '/searchBook': 'http://127.0.0.1:1122',
      '/addLocalBook': 'http://127.0.0.1:1122'
    }
  }
});
