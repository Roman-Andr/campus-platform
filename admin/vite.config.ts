import { readFileSync } from 'node:fs';
import react from '@vitejs/plugin-react';
import { defineConfig, loadEnv } from 'vite';
import { configDefaults } from 'vitest/config';

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, process.cwd(), '');
  const { version } = JSON.parse(
    readFileSync(new URL('./package.json', import.meta.url), 'utf8'),
  ) as { version: string };
  return {
    plugins: [react()],
    define: {
      'import.meta.env.VITE_CLIENT_VERSION': JSON.stringify(env.VITE_CLIENT_VERSION || version),
    },
    build: {
      sourcemap: false,
      // react-admin with MUI is ~850 kB minified; the panel is a desktop-only
      // internal tool, so one vendor bundle is fine until sections are lazy-loaded.
      chunkSizeWarningLimit: 1000,
    },
    server: {
      proxy: {
        '/api': { target: env.API_PROXY_TARGET || 'http://localhost:8000' },
      },
    },
    test: {
      globals: true,
      environment: 'jsdom',
      setupFiles: ['./src/test/setup.ts'],
      exclude: [...configDefaults.exclude, 'e2e/**'],
      coverage: {
        provider: 'v8',
        include: ['src/**/*.{ts,tsx}'],
        exclude: ['src/main.tsx', 'src/test/**', 'src/**/*.test.{ts,tsx}'],
        reporter: ['text', 'html', 'lcov'],
        thresholds: { lines: 80, branches: 80, functions: 80, statements: 80 },
      },
    },
  };
});
