// Where the app runs from: as plain Node.js (node server.js) or as a single
// executable file built by scripts/build.js, with the web page baked in.
const path = require('path');

let sea = null;
try {
  const s = require('node:sea');
  if (s.isSea()) sea = s;
} catch (_) { /* Node.js without single-executable support */ }

// Folder for .env and the default data directory: next to the executable when it
// is one, otherwise the folder that the source files are in.
const appDir = sea ? path.dirname(process.execPath) : __dirname;

// Reads .env like dotenv did: variables that are already set are not overwritten,
// and a missing file is fine. As plain Node.js it is read from the current folder,
// as an executable from the folder the executable is in.
function loadEnv() {
  const file = path.join(sea ? appDir : process.cwd(), '.env');
  try {
    process.loadEnvFile(file);
  } catch (err) {
    if (err.code !== 'ENOENT') {
      console.error(`Could not read ${file}: ${err.message}`);
      process.exit(1);
    }
  }
}

// The web page: from the executable, or from public/ on disk.
function indexHtml() {
  return sea ? sea.getAsset('index.html', 'utf8') : null;
}

// How to run the account commands, for help texts.
const commandName = sea ? path.basename(process.execPath).replace(/\.exe$/i, '') : 'node manage.js';

module.exports = { isSea: !!sea, appDir, loadEnv, indexHtml, commandName };
