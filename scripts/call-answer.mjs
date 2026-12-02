#!/usr/bin/env node
// The other side of a phone call test: one user on the web app (Nexconn Web Call SDK, fake microphone/camera)
// answers the next incoming call — or, with --dial, places one to the phone — optionally hangs up after a while,
// and prints each call phase as it changes. Used with mobile/integration_test/call_live_test.dart. LOCAL dev only.
//   node scripts/call-answer.mjs [--phone=9000000002] [--conv=deal_NQTZ0uftTJOD] [--hangup-after=SECONDS]
//                                [--dial=audio|video --dial-after=SECONDS] [--timeout=SECONDS] [--signal-port=PORT]
// --signal-port serves {"phase": "..."} on http://localhost:PORT/ so a phone test can wait for the call to be placed
// (adb reverse tcp:PORT tcp:PORT).
// Exits 0 when a call rang, connected and ended; 1 otherwise.
import { createRequire } from 'node:module';

const API = 'http://localhost:8787';
const WEB = 'http://localhost:5173';
const flag = (k, d) => process.argv.find((a) => a.startsWith(`--${k}=`))?.split('=')[1] ?? d;
const PHONE = flag('phone', '9000000002'); // Lakshmi
const CONV = flag('conv', 'deal_NQTZ0uftTJOD'); // her deal chat with Amit
const HANG = Number(flag('hangup-after', 0));
const TIMEOUT = Number(flag('timeout', 120)) * 1000;
const DIAL = flag('dial'); // place the call instead of answering one
const DIAL_AFTER = Number(flag('dial-after', 0)) * 1000; // time for the phone to start and connect
const SIGNAL_PORT = Number(flag('signal-port', 0));

const { chromium } = createRequire(new URL('../demo-video/package.json', import.meta.url))('playwright');
const token = (await (await fetch(`${API}/api/auth/verify`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ phone: PHONE, otp: '123456' }) })).json()).token;
const browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
const ctx = await browser.newContext({ permissions: ['microphone', 'camera'], viewport: { width: 420, height: 860 } });
await ctx.addInitScript((t) => localStorage.setItem('cc_token', t), token);
const page = await ctx.newPage();
await page.goto(`${WEB}/chat/${CONV}`);
await page.waitForSelector('[data-call="audio"]', { timeout: 30_000 });
await page.waitForTimeout(3000); // let the Call SDK connect

const state = () => page.evaluate(() => {
  const e = document.querySelector('[data-call-phase]');
  return { phase: e?.getAttribute('data-call-phase') ?? 'idle', media: e?.getAttribute('data-call-media') ?? '', result: e?.getAttribute('data-call-result') ?? '' };
});
let current = 'idle';
let server = null;
if (SIGNAL_PORT) {
  const { createServer } = await import('node:http');
  server = createServer((_req, res) => res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({ phase: current }))).listen(SIGNAL_PORT);
}
const t0 = Date.now();
const seen = new Set();
let last = '';
let activeAt = 0;
console.log('READY'); // the phone may call now
if (DIAL) {
  await page.waitForTimeout(DIAL_AFTER);
  await page.click(`[data-call="${DIAL}"]`);
}
while (Date.now() - t0 < TIMEOUT) {
  const s = await state();
  const key = `${s.phase} ${s.media} ${s.result}`.trim();
  if (key !== last) console.log(`[${((Date.now() - t0) / 1000).toFixed(1)}s] ${key}`);
  last = key;
  seen.add(s.phase);
  current = s.phase;
  if (s.phase === 'incoming' && !seen.has('answered')) {
    seen.add('answered');
    await page.waitForTimeout(800);
    await page.click('[data-call-action="accept"]');
  }
  if (s.phase === 'active' && !activeAt) activeAt = Date.now();
  if (activeAt && HANG && Date.now() - activeAt > HANG * 1000) {
    await page.click('[data-call-action="hangup"]').catch(() => {});
    activeAt = Infinity;
  }
  const rang = seen.has('incoming') || seen.has('outgoing');
  if (rang && s.phase === 'idle') break;
  await page.waitForTimeout(300);
}
await page.waitForTimeout(3000);
const line = await page.$$eval('[data-call-line]', (e) => e.slice(-1).map((x) => `${x.getAttribute('data-call-line')} "${x.textContent}"`)[0] ?? 'none');
console.log('last call line:', line);
await browser.close();
server?.close();
const ok = (seen.has('incoming') || seen.has('outgoing')) && seen.has('active');
console.log(ok ? 'OK rang, answered, ended' : `FAIL phases seen: ${[...seen].join(', ')}`);
process.exit(ok ? 0 : 1);
