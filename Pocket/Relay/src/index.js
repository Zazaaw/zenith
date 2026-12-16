// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

// Pocket's internet relay: passes sealed frames between one paired iPhone and
// its Mac when they aren't on the same network. It holds nothing and reads
// nothing: every binary message is already sealed with the pairing's key
// (PocketLocalSeal.swift), and the room's name is a hash made from it.
//
//   GET /v1/<room: 64 hex>/<mac|phone>   Upgrade: websocket
//   Authorization: Bearer <RELAY_TOKEN>
//
// Two fresh sockets make a pair: both hear the text "here", and from then on
// each one's binary messages go to the other. When either end goes, the other
// hears "gone" and is closed too (4001), since a session can't outlive one of
// its ends; it dials again and waits for a new pair. The word comes first
// because a close can wait on the connection under it for seconds.

import { DurableObject } from "cloudflare:workers";

const PATH = /^\/v1\/([0-9a-f]{64})\/(mac|phone)$/;
const GONE = 4001;
const REPLACED = 4002;

export default {
  async fetch(request, env) {
    const match = PATH.exec(new URL(request.url).pathname);
    if (!match) return new Response("Not found", { status: 404 });
    if (!(await allowed(request, env))) return new Response("Forbidden", { status: 403 });
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return new Response("Expected a WebSocket", { status: 426 });
    }
    return env.ROOMS.get(env.ROOMS.idFromName(match[1])).fetch(request);
  },
};

/** The access code, compared without saying how much of it was right. */
async function allowed(request, env) {
  if (!env.RELAY_TOKEN) return false;
  const encoder = new TextEncoder();
  const digest = (text) => crypto.subtle.digest("SHA-256", encoder.encode(text));
  const [given, wanted] = await Promise.all([
    digest(request.headers.get("Authorization") ?? ""),
    digest(`Bearer ${env.RELAY_TOKEN}`),
  ]);
  return crypto.subtle.timingSafeEqual(given, wanted);
}

/** One pairing's room. Hibernates between messages, so waiting costs nothing. */
export class Room extends DurableObject {
  async fetch(request) {
    const role = PATH.exec(new URL(request.url).pathname)[2];
    // The newest socket of a side wins: a phone that changed networks is back
    // before its old socket is known to be dead.
    for (const old of this.ctx.getWebSockets(role)) {
      drop(old, REPLACED, "replaced");
    }
    const { 0: client, 1: server } = new WebSocketPair();
    this.ctx.acceptWebSocket(server, [role]);
    server.serializeAttachment({ paired: false });

    const peer = this.peer(role);
    if (peer) {
      if (peer.deserializeAttachment()?.paired) {
        // It was talking to the socket just replaced.
        drop(peer, GONE, "gone");
      } else {
        for (const socket of [server, peer]) {
          socket.serializeAttachment({ paired: true });
          socket.send("here");
        }
      }
    }
    return new Response(null, { status: 101, webSocket: client });
  }

  /** The other side's live socket, if any. */
  peer(role) {
    return this.ctx
      .getWebSockets(role === "mac" ? "phone" : "mac")
      .find((socket) => socket.readyState === WebSocket.OPEN && !socket.deserializeAttachment()?.dropped);
  }

  webSocketMessage(socket, message) {
    if (typeof message === "string" || !socket.deserializeAttachment()?.paired) return;
    const [role] = this.ctx.getTags(socket);
    this.peer(role)?.send(message);
  }

  webSocketClose(socket, code) {
    this.left(socket);
    // 1005 and 1006 only describe a close; they can't be sent.
    drop(socket, code === 1005 || code === 1006 ? 1000 : code, "closed");
  }

  webSocketError(socket) {
    this.left(socket);
  }

  left(socket) {
    const state = socket.deserializeAttachment();
    if (!state?.paired || state.dropped) return;
    const [role] = this.ctx.getTags(socket);
    const peer = this.peer(role);
    if (peer?.deserializeAttachment()?.paired) drop(peer, GONE, "gone");
  }
}

function drop(socket, code, reason) {
  const state = socket.deserializeAttachment() ?? {};
  socket.serializeAttachment({ ...state, dropped: true });
  try {
    if (code === GONE || code === REPLACED) socket.send("gone");
    socket.close(code, reason);
  } catch {
    // Already closed.
  }
}
