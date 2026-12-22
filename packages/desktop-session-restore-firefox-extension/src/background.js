/* global browser */
"use strict";

const HOST = "desktop_session_restore";
const KEY = "desktop-session-restore-id";
// Upper bound on how long a label may stay if the host never asks to clear it.
const LABEL_TTL_MS = 8000;
const MAX_RETRY_MS = 60000;

const labelled = new Set();
let expiry = null;
let retryMs = 1000;

async function normalWindows() {
  const windows = await browser.windows.getAll({ windowTypes: ["normal"] });
  return windows.filter((window) => !window.incognito);
}

async function listWindows(enroll) {
  const result = [];
  for (const { id } of await normalWindows()) {
    let uuid = await browser.sessions.getWindowValue(id, KEY);
    if (!uuid && enroll) {
      uuid = crypto.randomUUID();
      await browser.sessions.setWindowValue(id, KEY, uuid);
    }
    result.push({ id, uuid: uuid || null });
  }
  return result;
}

async function clearLabels() {
  clearTimeout(expiry);
  for (const id of labelled) {
    // The window may have been closed since it was labelled.
    await browser.windows.update(id, { titlePreface: "" }).catch(() => {});
  }
  labelled.clear();
}

async function applyLabels(labels) {
  await clearLabels();
  for (const [id, titlePreface] of Object.entries(labels)) {
    labelled.add(Number(id));
    await browser.windows.update(Number(id), { titlePreface });
  }
  expiry = setTimeout(clearLabels, LABEL_TTL_MS);
}

const operations = {
  list: async (message) => ({
    windows: await listWindows(message.enroll === true),
  }),
  label: async (message) => {
    await applyLabels(message.labels);
  },
  clear: async () => {
    await clearLabels();
  },
};

async function handle(message) {
  if (!Object.hasOwn(operations, message.op)) {
    throw new Error(`unknown op: ${message.op}`);
  }
  return operations[message.op](message);
}

function connect() {
  const port = browser.runtime.connectNative(HOST);
  port.onMessage.addListener(async (message) => {
    retryMs = 1000;
    try {
      port.postMessage({ id: message.id, ok: true, ...(await handle(message)) });
    } catch (error) {
      port.postMessage({ id: message.id, ok: false, error: String(error) });
    }
  });
  port.onDisconnect.addListener(() => {
    clearLabels();
    setTimeout(connect, retryMs);
    retryMs = Math.min(retryMs * 2, MAX_RETRY_MS);
  });
}

connect();
