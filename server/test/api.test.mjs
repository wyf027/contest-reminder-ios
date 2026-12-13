import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash, generateKeyPairSync, verify } from 'node:crypto';
import { once } from 'node:events';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createAPI } from '../api.mjs';
import { createProviderToken, makeAlert } from '../apns.mjs';
import { ContestStore } from '../store.mjs';

test('registering and disabling a device requires its bearer key', async t => {
  const store = new ContestStore(':memory:');
  const server = createAPI(store, true);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(async () => {
    await new Promise(resolve => server.close(resolve));
    store.close();
  });
  const base = 'http://127.0.0.1:' + server.address().port;
  const put = (settings, key) => fetch(base + '/v1/subscription', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json', Authorization: 'Bearer ' + key },
    body: JSON.stringify(settings),
  });
  const token = 'b'.repeat(64);
  const installation = 'a'.repeat(64);
  const settings = { token, platforms: ['leetcode', 'cses', 'luogu', 'acwing'], leadMinutes: 15 };
  assert.equal((await put(settings, 'guessed')).status, 401);
  assert.equal((await put({ ...settings, platforms: ['no-such-platform'] }, installation)).status, 400);
  assert.equal((await put(settings, installation)).status, 204);
  const installationHash = createHash('sha256').update(installation).digest('hex');
  const saved = store.db.prepare('SELECT platforms FROM subscriptions WHERE installation = ?').get(installationHash);
  assert.deepEqual(JSON.parse(saved.platforms), ['leetcode', 'cses', 'luogu']);
  assert.equal((await put(settings, 'c'.repeat(64))).status, 409);
  assert.equal((await put({ token: null, platforms: [], leadMinutes: 15 }, installation)).status, 204);
  assert.equal((await put(settings, 'c'.repeat(64))).status, 204);
  assert.equal((await (await fetch(base + '/v1/contests')).json()).pushAvailable, true);

  const now = Math.floor(Date.now() / 1000);
  store.updateSource('luogu', [{
    id: 'luogu:42', title: 'Public contest', startsAt: now + 15 * 60, endsAt: now + 3600,
    url: 'https://www.luogu.com.cn/contest/42',
  }], now);
  const legacy = await (await fetch(base + '/v1/contests')).json();
  const current = await (await fetch(base + '/v2/contests')).json();
  assert.equal(legacy.contests.length, 0);
  assert.equal(legacy.sources.length, 0);
  assert.equal(current.contests[0].id, 'luogu:42');
  assert.equal(current.sources[0].platform, 'luogu');
  assert.match(makeAlert(current.contests[0], now).aps.alert.body, /^洛谷/);
});

test('reopening a schedule database drops retired AcWing entries and pending reminders', t => {
  const directory = mkdtempSync(join(tmpdir(), 'contest-reminder-'));
  t.after(() => rmSync(directory, { recursive: true, force: true }));
  const path = join(directory, 'schedule.sqlite');
  const now = 1795500000;
  const installed = new ContestStore(path);
  for (const platform of ['acwing', 'luogu']) {
    installed.updateSource(platform, [{
      id: platform + ':42', title: 'Contest', startsAt: now + 600, endsAt: now + 3600,
      url: 'https://example.com/contest/42',
    }], now);
  }
  installed.setSubscription('device', { token: 'test', platforms: ['acwing', 'luogu'], leadMinutes: 15 }, now);
  assert.equal(installed.due(now).length, 2);
  installed.close();

  const upgraded = new ContestStore(path);
  try {
    const { contests, sources } = upgraded.schedule(now);
    assert.deepEqual(contests.map(event => event.platform), ['luogu']);
    assert.deepEqual(sources.map(source => source.platform), ['luogu']);
    assert.deepEqual(upgraded.due(now).map(reminder => reminder.platform), ['luogu']);
  } finally {
    upgraded.close();
  }
});

test('APNs provider tokens use a verifiable raw ES256 signature', () => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const jwt = createProviderToken('PRIVATEKEY', 'TEAMIDTEST', privateKey, 1796000000);
  const [header, payload, signature] = jwt.split('.');
  assert.deepEqual(JSON.parse(Buffer.from(header, 'base64url')), { alg: 'ES256', kid: 'PRIVATEKEY' });
  assert.deepEqual(JSON.parse(Buffer.from(payload, 'base64url')), { iss: 'TEAMIDTEST', iat: 1796000000 });
  assert.equal(verify('sha256', Buffer.from(header + '.' + payload),
    { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')), true);
});

test('an APNs alert opens the official URL and uses the remaining time after a retry', () => {
  const reminder = {
    title: 'AtCoder Beginner Contest 486', platform: 'atcoder',
    url: 'https://atcoder.jp/contests/abc486', startsAt: 1795867200, id: 'atcoder:abc486',
  };
  const alert = makeAlert(reminder, 1795866900);
  assert.match(alert.aps.alert.body, /5 分钟/);
  assert.equal(alert.aps.sound, 'default');
  assert.equal(alert.contestURL, 'https://atcoder.jp/contests/abc486');
});
