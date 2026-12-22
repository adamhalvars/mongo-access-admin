#!/usr/bin/env node
// Builds MongoDB Access Admin as one executable file for this computer's system:
///
//   npm run build        ->  dist/mongo-access-admin-<os>-<arch>[.exe]  and  dist/SHA256SUMS.txt
//
// The file contains Node.js, the app's code, its packages and the web page, so the
// computer that runs it needs no Node.js, npm or download from the npm registry.
// Needs Node.js 25.5 or newer to build (node --build-sea); the Node.js that builds
// is the Node.js inside the file. Build on each system you want a file for
// (.github/workflows/release.yml does this for Windows, Linux and macOS).
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { execFileSync } = require('child_process');

const root = path.resolve(__dirname, '..');
const dist = path.join(root, 'dist');
const work = path.join(dist, 'build');
const platform = { win32: 'win', darwin: 'macos', linux: 'linux' }[process.platform] || process.platform;
const exe = path.join(dist, `mongo-access-admin-${platform}-${process.arch}${process.platform === 'win32' ? '.exe' : ''}`);

function step(msg) { console.log(`==> ${msg}`); }
function run(cmd, args) { execFileSync(cmd, args, { stdio: 'inherit', cwd: root }); }

const [major, minor] = process.versions.node.split('.').map(Number);
if (major < 25 || (major === 25 && minor < 5)) {
  console.error(`Building needs Node.js 25.5 or newer (node --build-sea), this is ${process.version}.`);
  process.exit(1);
}

fs.rmSync(work, { recursive: true, force: true });
fs.mkdirSync(work, { recursive: true });

// 1. One JavaScript file with the app and the packages it uses.
step('Bundling the code with esbuild');
const bundle = path.join(work, 'app.js');
require('esbuild').buildSync({
  entryPoints: [path.join(root, 'main.js')],
  outfile: bundle,
  bundle: true,
  platform: 'node',
  format: 'cjs',
  target: `node${major}`,
  legalComments: 'none',
  logLevel: 'warning',
  // Optional MongoDB add-ons (Kerberos, compression, AWS/GCP sign-in, client-side
  // encryption, SOCKS proxy). The driver loads them only if they are installed and
  // works without them; they are not part of this app.
  external: [
    'kerberos', 'snappy', '@mongodb-js/zstd', 'mongodb-client-encryption',
    '@aws-sdk/credential-providers', 'gcp-metadata', 'socks',
  ],
});

// 2. Node.js with the bundle and the web page inside.
step(`Building ${path.relative(root, exe)} with Node.js ${process.version}`);
const config = path.join(work, 'sea-config.json');
fs.writeFileSync(config, JSON.stringify({
  main: bundle,
  output: exe,
  disableExperimentalSEAWarning: true,
  // Plain JavaScript only, so the same build steps work on every system.
  useSnapshot: false,
  useCodeCache: false,
  assets: { 'index.html': path.join(root, 'public', 'index.html') },
}, null, 2));
fs.rmSync(exe, { force: true });
run(process.execPath, ['--build-sea', config]);

// macOS refuses to run a changed binary until it is signed again (ad hoc is enough).
if (process.platform === 'darwin') run('codesign', ['--sign', '-', '--force', exe]);

// 3. Checksums, so the installers can check the download.
const sums = path.join(dist, 'SHA256SUMS.txt');
const lines = fs.readdirSync(dist)
  .filter((f) => f.startsWith('mongo-access-admin-'))
  .sort()
  .map((f) => `${crypto.createHash('sha256').update(fs.readFileSync(path.join(dist, f))).digest('hex')}  ${f}`);
fs.writeFileSync(sums, lines.join('\n') + '\n');
fs.rmSync(work, { recursive: true, force: true });

const mb = (fs.statSync(exe).size / 1024 / 1024).toFixed(0);
step(`Done: ${path.relative(root, exe)} (${mb} MB)`);
