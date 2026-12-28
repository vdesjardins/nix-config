const root = `${process.argv[2]}/lib/pi-roam/node_modules/@earendil-works/pi-env/dist/index.js`;
const { Connection, localDaemon } = await import(root);
const connection = new Connection({ command: [localDaemon()] });
const { version } = await connection.info();
console.log("daemon", localDaemon().replace(/^.*node_modules\//, ""), "version", version);
await connection.close?.();
process.exit(0);
