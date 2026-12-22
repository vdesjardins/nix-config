const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs.readFileSync(process.env.BACKGROUND_JS, "utf8");

function load(windows) {
  const values = new Map();
  const prefaces = new Map();
  const replies = [];
  let onMessage;
  let uuid = 0;
  const browser = {
    windows: {
      getAll: async () => windows,
      update: async (id, { titlePreface }) => prefaces.set(id, titlePreface),
    },
    sessions: {
      getWindowValue: async (id) => values.get(id),
      setWindowValue: async (id, _key, value) => values.set(id, value),
    },
    runtime: {
      connectNative: () => ({
        onMessage: { addListener: (listener) => (onMessage = listener) },
        onDisconnect: { addListener: () => {} },
        postMessage: (message) => replies.push(message),
      }),
    },
  };
  vm.runInNewContext(source, {
    browser,
    crypto: { randomUUID: () => `uuid-${++uuid}` },
    setTimeout: () => 0,
    clearTimeout: () => {},
  });
  const send = async (message) => {
    await onMessage(message);
    // Objects from the vm realm have foreign prototypes.
    return JSON.parse(JSON.stringify(replies.at(-1)));
  };
  return { send, values, prefaces };
}

test("list mints values only when enrolling and keeps them", async () => {
  const { send, values } = load([{ id: 1 }, { id: 2, incognito: true }]);
  assert.deepStrictEqual((await send({ id: 1, op: "list" })).windows, [{ id: 1, uuid: null }]);
  assert.strictEqual(values.size, 0);
  for (const id of [2, 3]) {
    const reply = await send({ id, op: "list", enroll: true });
    assert.deepStrictEqual(reply.windows, [{ id: 1, uuid: "uuid-1" }]);
  }
});

test("clear removes every applied label", async () => {
  const { send, prefaces } = load([]);
  await send({ id: 1, op: "label", labels: { 1: "[a] ", 2: "[b] " } });
  assert.strictEqual(prefaces.get(1), "[a] ");
  await send({ id: 2, op: "clear" });
  assert.deepStrictEqual([...prefaces.values()], ["", ""]);
});

test("unknown operations are reported as failures", async () => {
  const { send } = load([]);
  assert.strictEqual((await send({ id: 7, op: "nope" })).ok, false);
});
