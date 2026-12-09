// ax vault v2: passphrase + optional keyfile, memory-hard KDF, AEAD.
// The cipher is AES-256-GCM (no known practical break, quantum-resistant at
// 128-bit effective strength). The real hardening is the KDF and key custody:
//   - scrypt N=2^17, r=8, p=1 (memory-hard, slows guessing)
//   - optional separate keyfile (keep it on a phone/second USB, NOT this disk)
// Usage:
//   set AX_VAULT_PASSPHRASE=... [AX_VAULT_KEYFILE=...] [AX_VAULT_VALUE=...]
//   node vault.mjs keygen <path>     create a random 32-byte keyfile
//   node vault.mjs set NAME
//   node vault.mjs env | shell | list | remove NAME
import { createHash, randomBytes, scryptSync, createCipheriv, createDecipheriv } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import readline from 'node:readline';

const here = dirname(fileURLToPath(import.meta.url));
const root = process.env.AX_ROOT || dirname(here);
const file = join(root, 'state', 'keys', 'vault.json');
const DEFAULT_KDF = { name: 'scrypt', N: 1 << 17, r: 8, p: 1, maxmem: 256 * 1024 * 1024 };

function ask(question) {
  return new Promise((resolvePromise) => {
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: false });
    process.stdout.write(question);
    rl.question('', (answer) => {
      rl.close();
      process.stdout.write('\n');
      resolvePromise(answer);
    });
  });
}

async function passphrase() {
  if (process.env.AX_VAULT_PASSPHRASE) return process.env.AX_VAULT_PASSPHRASE;
  return await ask('Vault passphrase: ');
}

function keyfilePath() {
  const explicit = process.env.AX_VAULT_KEYFILE;
  if (explicit) return resolve(explicit);
  const pointer = join(root, 'state', 'keys', 'keyfile.path');
  if (existsSync(pointer)) {
    const p = readFileSync(pointer, 'utf8').trim();
    if (p) return resolve(p);
  }
  return null;
}

function derive(pass, salt, kdf, length = 32) {
  const params = { N: kdf.N, r: kdf.r, p: kdf.p, maxmem: kdf.maxmem };
  const kf = keyfilePath();
  let material = pass;
  if (kdf.keyfile === true) {
    if (!kf || !existsSync(kf)) throw new Error(`keyfile required but not found: ${kf ?? '(unset)'}`);
    material += '\0' + createHash('sha256').update(readFileSync(kf)).digest('hex');
  }
  return scryptSync(material, salt, length, params);
}

function aesEncrypt(key, plaintext) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  const ct = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  return { iv, tag: cipher.getAuthTag(), ct };
}

function aesDecrypt(key, iv, tag, ct) {
  const decipher = createDecipheriv('aes-256-gcm', key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ct), decipher.final()]);
}

function chachaEncrypt(key, plaintext) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('chacha20-poly1305', key, iv);
  const ct = Buffer.concat([cipher.update(plaintext), cipher.final()]);
  return { iv, tag: cipher.getAuthTag(), ct };
}

function chachaDecrypt(key, iv, tag, ct) {
  const decipher = createDecipheriv('chacha20-poly1305', key, iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ct), decipher.final()]);
}

function readVault(pass) {
  if (!existsSync(file)) return {};
  const doc = JSON.parse(readFileSync(file, 'utf8'));
  if (doc.v === 1) {
    const key = scryptSync(pass, Buffer.from(doc.salt, 'base64'), 32);
    return decryptWith(doc, key);
  }
  const kdf = doc.kdf ?? DEFAULT_KDF;
  const salt = Buffer.from(doc.salt, 'base64');
  if (doc.v === 3) {
    const key = derive(pass, salt, kdf, 64);
    const inner = aesDecrypt(key.subarray(32), Buffer.from(doc.iv2, 'base64'), Buffer.from(doc.tag2, 'base64'), Buffer.from(doc.ct2, 'base64'));
    const plain = chachaDecrypt(key.subarray(0, 32), Buffer.from(doc.iv1, 'base64'), Buffer.from(doc.tag1, 'base64'), inner);
    return JSON.parse(plain.toString('utf8'));
  }
  const key = derive(pass, salt, kdf, 32);
  return decryptWith(doc, key);
}

function decryptWith(doc, key) {
  const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(doc.iv, 'base64'));
  decipher.setAuthTag(Buffer.from(doc.tag, 'base64'));
  const text = Buffer.concat([decipher.update(Buffer.from(doc.ct, 'base64')), decipher.final()]).toString('utf8');
  return JSON.parse(text);
}

function writeVault(pass, data, useKeyfile) {
  mkdirSync(dirname(file), { recursive: true });
  const kdf = { ...DEFAULT_KDF, keyfile: useKeyfile };
  const salt = randomBytes(16);
  const key = derive(pass, salt, kdf, 64);
  const plain = Buffer.from(JSON.stringify(data), 'utf8');
  // Layer 1: ChaCha20-Poly1305, layer 2: AES-256-GCM over the whole layer-1 blob.
  const inner = chachaEncrypt(key.subarray(0, 32), plain);
  const outer = aesEncrypt(key.subarray(32), inner.ct);
  writeFileSync(file, JSON.stringify({
    v: 3,
    kdf,
    salt: salt.toString('base64'),
    iv1: inner.iv.toString('base64'),
    tag1: inner.tag.toString('base64'),
    iv2: outer.iv.toString('base64'),
    tag2: outer.tag.toString('base64'),
    ct2: outer.ct.toString('base64'),
    note: 'ChaCha20-Poly1305 inside AES-256-GCM; keys from scrypt(passphrase [+ keyfile])',
  }, null, 2));
}

function existingKeyfileFlag() {
  if (!existsSync(file)) return false;
  try {
    const doc = JSON.parse(readFileSync(file, 'utf8'));
    return doc?.kdf?.keyfile === true;
  } catch {
    return false;
  }
}

const [cmd, name] = process.argv.slice(2);

if (cmd === 'keygen') {
  const target = name || 'ax-vault.key';
  const key = randomBytes(32);
  mkdirSync(dirname(resolve(target)), { recursive: true });
  writeFileSync(resolve(target), key.toString('base64') + '\n', { mode: 0o600 });
  console.log(`keyfile written: ${resolve(target)}`);
  console.log('Move it to a phone or a second USB. Do NOT keep it on this disk.');
  process.exit(0);
}

const pass = await passphrase();
try {
  if (cmd === 'set') {
    if (!name) throw new Error('usage: set NAME');
    const value = process.env.AX_VAULT_VALUE;
    if (!value) throw new Error('AX_VAULT_VALUE is empty');
    const data = existsSync(file) ? readVault(pass) : {};
    const useKeyfile = existingKeyfileFlag() || Boolean(keyfilePath());
    data[name] = value;
    writeVault(pass, data, useKeyfile);
    console.log(`stored ${name}${useKeyfile ? ' (passphrase + keyfile)' : ' (passphrase only)'}`);
  } else if (cmd === 'list') {
    console.log(Object.keys(existsSync(file) ? readVault(pass) : {}).join('\n'));
  } else if (cmd === 'env') {
    const data = existsSync(file) ? readVault(pass) : {};
    for (const [k, v] of Object.entries(data)) console.log(`${k}=${v}`);
  } else if (cmd === 'shell') {
    const data = existsSync(file) ? readVault(pass) : {};
    for (const [k, v] of Object.entries(data)) {
      const quoted = String(v).replace(/'/g, `'\\''`);
      console.log(`export ${k}='${quoted}'`);
    }
  } else if (cmd === 'remove') {
    const data = existsSync(file) ? readVault(pass) : {};
    delete data[name];
    writeVault(pass, data, existingKeyfileFlag());
    console.log(`removed ${name}`);
  } else {
    throw new Error('usage: keygen|set|list|env|shell|remove');
  }
} catch (error) {
  console.error(`vault: ${error.message}`);
  process.exit(1);
}
