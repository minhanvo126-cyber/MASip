import { defineConfig } from 'astro/config';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://minhanvo126-cyber.github.io',
  output: 'static',
  build: {
    format: 'file'
  },
  vite: {
    plugins: [tailwindcss()]
  }
});
