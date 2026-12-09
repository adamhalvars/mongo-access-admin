// Entry point of the single executable (see scripts/build.js).
//
//   mongo-access-admin                  start the app (same as node server.js)
//   mongo-access-admin <command>        manage app accounts (same as node manage.js <command>)
//   mongo-access-admin healthcheck      exit 0 if the app answers on /healthz
//   mongo-access-admin --version
const { version } = require('./package.json');

const MANAGE = ['list-users', 'add-user', 'reset-password', 'set-role', 'delete-user', 'setup-code'];
const cmd = process.argv[2];

if (cmd === undefined || cmd === 'start') {
  require('./server');
} else if (MANAGE.includes(cmd)) {
  require('./manage');
} else if (cmd === 'healthcheck') {
  require('./healthcheck');
} else if (cmd === '--version' || cmd === '-v') {
  console.log(`${version} (Node.js ${process.version})`);
} else {
  if (!['help', '--help', '-h'].includes(cmd)) console.error(`Unknown command: ${cmd}\n`);
  const run = require('./runtime').commandName;
  console.log(`MongoDB Access Admin ${version}

  ${run}                         start the app
  ${run} list-users              list app accounts
  ${run} add-user <username> [admin|operator|viewer]
  ${run} reset-password <username>
  ${run} set-role <username> <admin|operator|viewer>
  ${run} delete-user <username>
  ${run} setup-code              show the one-time setup code
  ${run} healthcheck             exit 0 if the app answers
  ${run} --version

Settings come from environment variables or a .env file next to the program.`);
  process.exit(['help', '--help', '-h'].includes(cmd) ? 0 : 1);
}
