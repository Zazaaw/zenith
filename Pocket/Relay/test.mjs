// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

// Plays both ends against a running relay:
//   RELAY_URL=ws://127.0.0.1:8799 RELAY_TOKEN=… node test.mjs
// Node's own WebSocket takes the Authorization header as an option.

import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";

const base = process.env.RELAY_URL;
const token = process.env.RELAY_TOKEN;
const http = base.replace(/^ws/, "http");

function dial(room, role, code = token) {
  const socket = new WebSocket(`${base}/v1/${room}/${role}`, { headers: { Authorization: `Bearer ${code}` } });
  socket.binaryType = "arraybuffer";
  const inbox = [];
  const waiting = [];
  const push = (event) => (waiting.length ? waiting.shift()(event) : inbox.push(event));
  socket.addEventListener("message", ({ data }) => push(typeof data === "string" ? data : Buffer.from(data)));
  socket.addEventListener("close", ({ code }) => push({ closed: code }));
  const next = (ms = 5000) =>
    inbox.length
      ? Promise.resolve(inbox.shift())
      : new Promise((resolve) => {
          const take = (event) => (clearTimeout(timer), resolve(event));
          const timer = setTimeout(() => (waiting.splice(waiting.indexOf(take), 1), resolve("nothing")), ms);
          waiting.push(take);
        });
  const open = new Promise((resolve) => {
    socket.addEventListener("open", () => resolve(true));
    socket.addEventListener("error", () => resolve(false));
  });
  return { socket, next, open };
}

const newRoom = () => randomBytes(32).toString("hex");
const tests = {
  async "refuses a wrong code and a bad path"() {
    assert.equal(await dial(newRoom(), "mac", "wrong").open, false);
    assert.equal((await fetch(`${http}/v1/${newRoom()}/mac`)).status, 403);
    assert.equal((await fetch(`${http}/`)).status, 404);
    assert.equal((await fetch(`${http}/v1/short/mac`, { headers: { Authorization: `Bearer ${token}` } })).status, 404);
  },
  async "pairs both ends and passes bytes both ways, whole and in order"() {
    const room = newRoom();
    const mac = dial(room, "mac");
    await mac.open;
    assert.equal(await mac.next(400), "nothing");
    const phone = dial(room, "phone");
    assert.equal(await phone.next(), "here");
    assert.equal(await mac.next(), "here");
    const frames = [randomBytes(1), randomBytes(1000), randomBytes(600_000)];
    for (const frame of frames) mac.socket.send(frame);
    for (const frame of frames) assert.ok(frame.equals(await phone.next()));
    phone.socket.send(frames[1]);
    assert.ok(frames[1].equals(await mac.next()));
    mac.socket.close(); phone.socket.close();
  },
  async "keeps rooms apart"() {
    const a = dial(newRoom(), "mac"), b = dial(newRoom(), "phone");
    await Promise.all([a.open, b.open]);
    a.socket.send(randomBytes(10));
    assert.equal(await b.next(500), "nothing");
    a.socket.close(); b.socket.close();
  },
  async "lets the other end go when one leaves, then pairs again"() {
    const room = newRoom();
    const mac = dial(room, "mac"), phone = dial(room, "phone");
    assert.equal(await mac.next(), "here"); assert.equal(await phone.next(), "here");
    phone.socket.close();
    assert.equal(await mac.next(), "gone");
    const mac2 = dial(room, "mac");
    await mac2.open;
    const phone2 = dial(room, "phone");
    assert.equal(await phone2.next(), "here"); assert.equal(await mac2.next(), "here");
    mac2.socket.close(); phone2.socket.close();
  },
  async "a phone back on another network replaces its old socket"() {
    const room = newRoom();
    const mac = dial(room, "mac"), phone = dial(room, "phone");
    assert.equal(await mac.next(), "here"); assert.equal(await phone.next(), "here");
    const phone2 = dial(room, "phone");
    assert.equal(await phone.next(), "gone");
    assert.equal(await mac.next(), "gone");
    const mac2 = dial(room, "mac");
    assert.equal(await mac2.next(), "here"); assert.equal(await phone2.next(), "here");
    const frame = randomBytes(64);
    mac2.socket.send(frame);
    assert.ok(frame.equals(await phone2.next()));
    mac2.socket.close(); phone2.socket.close();
  },
};

let failed = 0;
for (const [name, run] of Object.entries(tests)) {
  try { await run(); console.log(`ok   ${name}`); }
  catch (error) { failed += 1; console.log(`FAIL ${name}\n     ${error.message}`); }
}
process.exit(failed ? 1 : 0);
