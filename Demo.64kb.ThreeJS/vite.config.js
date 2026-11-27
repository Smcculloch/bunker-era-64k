import { defineConfig } from 'vite';

export default defineConfig({
  server: {
    port: 5173,
    // The scene shader lives in the native project next door.
    fs: { allow: ['..'] },
  },
});
