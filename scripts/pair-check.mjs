#!/usr/bin/env node
// Scheduled health check for one pair of users: a chat message each way and one short voice call, through the real
// web app in two browser sessions (Nexconn Web chat + Call SDKs). Small on purpose: run it every 30–60 minutes,
// rotating pairs, instead of a burst (see docs/TESTING.md). LOCAL dev only: web :5173, API :8787, dev DB.
//   node scripts/pair-check.mjs [--pair=N | --a=PHONE --b=PHONE] [--no-call] [--log=FILE]
// Prints one JSON line (also appended to --log) and exits 1 if any step failed.
import { appendFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const API = 'http://localhost:8787';
const WEB = 'http://localhost:5173';
const args = process.argv.slice(2);
const flag = (k) => args.find((a) => a.startsWith(`--${k}=`))?.split('=').slice(1).join('=');

// Pairs that share a deal or Goods conversation on the dev DB (different languages where possible).
const PAIRS = [
  ['9000000001', '9000000002'], // Amit (en) ↔ Lakshmi (ta), deal
  ['9000000003', '9000000001'], // Sree (ta) → Amit, deal
  ['9000001001', '9000001005'], // Velan ↔ Murali, Goods
  ['9000001005', '9000001004'], // Murali ↔ Annai, Goods
  ['9000002001', '9000002005'], // Nila ↔ Vel, Goods
  ['9400000002', '9400000001'], // Test owners (bn ↔ te), Goods
];
const index = flag('pair') != null ? Number(flag('pair')) : Math.floor(Date.now() / 1_800_000); // new pair every 30 min
const [PHONE_A, PHONE_B] = flag('a') && flag('b') ? [flag('a'), flag('b')] : PAIRS[index % PAIRS.length];

const result = { at: new Date().toISOString(), a: PHONE_A, b: PHONE_B, steps: {}, ok: true };
const step = (name, ok, detail = '') => {
  result.steps[name] = ok ? 'ok' : `FAIL ${detail}`.trim();
  if (!ok) result.ok = false;
};

async function api(method, path, body, token) {
  const r = await fetch(API + path, {
    method,
    headers: { 'content-type': 'application/json', ...(token ? { authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(30_000),
  });
  return r.json().catch(() => ({}));
}

let browser;
try {
  const { chromium } = createRequire(new URL('../demo-video/package.json', import.meta.url))('playwright');
  const A = await api('POST', '/api/auth/verify', { phone: PHONE_A, otp: '123456' });
  const B = await api('POST', '/api/auth/verify', { phone: PHONE_B, otp: '123456' });
  const inbox = await api('GET', '/api/conversations', undefined, A.token);
  const list = Array.isArray(inbox) ? inbox : inbox.conversations ?? [];
  const conv = list.find((c) => ['deal', 'goods'].includes(c.kind) && (c.counterpart?.id === B.user.business_id || (c.business_ids ?? []).includes(B.user.business_id)));
  if (!conv) throw new Error(`no conversation between ${PHONE_A} and ${PHONE_B}`);
  result.conversation = conv.id;

  browser = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
  const open = async (token) => {
    const ctx = await browser.newContext({ permissions: ['microphone', 'camera'], viewport: { width: 420, height: 860 } });
    await ctx.addInitScript((t) => localStorage.setItem('cc_token', t), token);
    const page = await ctx.newPage();
    await page.goto(`${WEB}/chat/${conv.id}`);
    await page.waitForSelector('textarea', { timeout: 30_000 });
    await page.waitForTimeout(3000); // Nexconn connect
    return page;
  };
  const pa = await open(A.token);
  const pb = await open(B.token);

  // Chat both ways. Each line carries a unique number, which survives translation.
  const send = async (from, to, label) => {
    const n = String(10000 + Math.floor(Math.random() * 89999));
    await from.fill('textarea', `Pair check ${n} pieces ready`);
    await from.keyboard.press('Enter');
    const t0 = Date.now();
    const got = await to.waitForFunction((x) => document.body.innerText.includes(x), n, { timeout: 20_000 }).then(() => true, () => false);
    step(label, got, got ? '' : 'not received in 20 s');
    if (got) result[`${label}_ms`] = Date.now() - t0;
  };
  await send(pa, pb, 'chat_a_to_b');
  await send(pb, pa, 'chat_b_to_a');

  // One short voice call, A → B, B answers, A hangs up after 4 s.
  if (!args.includes('--no-call')) {
    const phase = (p) => p.evaluate(() => document.querySelector('[data-call-phase]')?.getAttribute('data-call-phase') ?? 'idle');
    const until = async (p, want, ms) => {
      const end = Date.now() + ms;
      while (Date.now() < end) {
        if (want.includes(await phase(p))) return true;
        await p.waitForTimeout(250);
      }
      return false;
    };
    const lines = (p) => p.$$eval('[data-call-line]', (e) => e.length);
    const before = await lines(pb);
    await pa.click('[data-call="audio"]');
    step('call_rings', await until(pb, ['incoming'], 25_000));
    if (result.steps.call_rings === 'ok') {
      await pb.click('[data-call-action="accept"]');
      step('call_connects', (await until(pa, ['active'], 25_000)) && (await until(pb, ['active'], 5_000)));
      await pa.waitForTimeout(4000);
      await pa.click('[data-call-action="hangup"]').catch(() => {});
      step('call_ends_both', (await until(pa, ['ended', 'idle'], 15_000)) && (await until(pb, ['ended', 'idle'], 15_000)));
      await pb.waitForTimeout(5000);
      step('call_line', (await lines(pb)) === before + 1);
    }
  }
} catch (e) {
  step('run', false, String(e?.message ?? e).slice(0, 200));
} finally {
  await browser?.close().catch(() => {});
}

const line = JSON.stringify(result);
console.log(line);
if (flag('log')) appendFileSync(flag('log'), line + '\n');
process.exit(result.ok ? 0 : 1);
