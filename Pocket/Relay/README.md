# Pocket's internet relay

Pocket Remote's trackpad, keyboard and screen go straight from the iPhone to the
Mac on the same network. Away from it, both ends dial this relay instead: a small
Cloudflare Worker with one Durable Object per pairing. It passes messages between
the two ends and keeps nothing.

Everything it passes is already sealed with the pairing's key, which is only ever
in the QR code. The relay sees a room name (a hash), the size of the messages and
when they go. The access code keeps other people from using your relay's quota.

## Set up

You need a free Cloudflare account and Node 22 or later.

```sh
npm install --global wrangler
wrangler login
wrangler deploy
openssl rand -base64 33 | tr '+/' '-_' | tee /dev/tty | wrangler secret put RELAY_TOKEN
```

`deploy` prints the relay's address. In Zenith, open Settings → iPhone & Watch →
Remote, turn on **Away from Wi-Fi**, and enter the address and the access code the
last command printed. The phone gets both inside the Mac's sealed state, so there is
nothing to set up on it.

Until `RELAY_TOKEN` is set the relay refuses everyone.

## Limits

The free plan counts 100,000 requests a day, and 20 incoming WebSocket messages as
one request. Zenith sends at most 15 pictures a second and the phone answers each,
so a day holds many hours of a moving screen; a still one sends nothing. Data
transfer isn't billed. The picture takes up to 900 kbit/s, some 400 MB an hour.

## Test

```sh
wrangler dev --port 8799 --var RELAY_TOKEN:local-test
RELAY_URL=ws://127.0.0.1:8799 RELAY_TOKEN=local-test node test.mjs
```

PocketKit has the two ends' own tests against a running relay:

```sh
cd ../PocketKit
POCKET_FAR_URL=https://… POCKET_FAR_CODE=… swift test --filter FarLink
```
