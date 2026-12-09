import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const manifest = join(root, 'runtime', 'win-x64', 'dsh', 'node_modules', '@deepseek-ai', 'dsh', 'package.json');
console.log(JSON.parse(readFileSync(manifest, 'utf8')).version);
