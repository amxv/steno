// Package the generated Astro site for a Vercel prebuilt deployment.

import { cpSync, existsSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';

const dist = path.resolve('dist');
if (!existsSync(path.join(dist, 'index.html'))) {
  throw new Error('Missing dist/index.html; build the site first.');
}
const output = path.resolve('.vercel/output');
rmSync(output, { recursive: true, force: true });
mkdirSync(output, { recursive: true });
cpSync(dist, path.join(output, 'static'), { recursive: true });
writeFileSync(path.join(output, 'config.json'), JSON.stringify({
  version: 3,
  routes: [
    { handle: 'filesystem' },
    { src: '/', dest: '/index.html' },
    { src: '/(.*)/', dest: '/$1/index.html' },
    { src: '/(.*)', dest: '/$1/index.html' }
  ]
}, null, 2) + '\n');
