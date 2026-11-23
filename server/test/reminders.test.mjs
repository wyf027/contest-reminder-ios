import test from 'node:test';
import assert from 'node:assert/strict';
import { ContestStore } from '../store.mjs';
import { sendDueReminders } from '../reminders.mjs';

const start = 1796000000;
const contest = {
  id: 'codeforces:10', platform: 'codeforces', title: 'Round 10',
  startsAt: start, endsAt: start + 7200, url: 'https://codeforces.com/contest/10',
};
const token = 'f'.repeat(64);
const accept = async () => ({ status: 200 });

function fixture(t, time = start - 1000) {
  const db = new ContestStore(':memory:');
  t.after(() => db.close());
  db.updateSource('codeforces', [contest], time);
  db.setSubscription('device-a', { token, platforms: ['codeforces'], leadMinutes: 15 }, time);
  return db;
}

test('sends at the reminder window and does not resend even if lead time changes', async t => {
  const db = fixture(t);
  assert.deepEqual(await sendDueReminders(db, accept, start - 901), { accepted: 0, attempted: 0 });
  assert.deepEqual(await sendDueReminders(db, accept, start - 900), { accepted: 1, attempted: 1 });
  db.setSubscription('device-a', { token, platforms: ['codeforces'], leadMinutes: 5 }, start - 400);
  assert.deepEqual(await sendDueReminders(db, accept, start - 300), { accepted: 0, attempted: 0 });
});

test('a reschedule re-arms a reminder for the new time only', async t => {
  const db = fixture(t);
  assert.equal((await sendDueReminders(db, accept, start - 900)).accepted, 1);
  db.updateSource('codeforces', [{ ...contest, startsAt: start + 3600, endsAt: start + 10800 }], start - 700);
  assert.equal((await sendDueReminders(db, accept, start - 650)).attempted, 0);
  assert.equal((await sendDueReminders(db, accept, start + 2700)).accepted, 1);
});

test('a successful empty snapshot removes cancelled contests and a disabled device gets no pushes', async t => {
  const db = fixture(t);
  db.updateSource('codeforces', [], start - 920);
  assert.equal(db.schedule(start - 900).contests.length, 0);
  assert.equal((await sendDueReminders(db, accept, start - 900)).attempted, 0);
  db.updateSource('codeforces', [contest], start - 850);
  db.setSubscription('device-a', { token: null, platforms: [], leadMinutes: 15 }, start - 850);
  assert.equal((await sendDueReminders(db, accept, start - 800)).attempted, 0);
});

test('a temporary push failure is retried and never sent after the contest starts', async t => {
  const db = fixture(t);
  const unavailable = async () => ({ status: 503 });
  assert.deepEqual(await sendDueReminders(db, unavailable, start - 900), { accepted: 0, attempted: 1 });
  assert.equal((await sendDueReminders(db, accept, start - 899)).attempted, 0);
  assert.equal((await sendDueReminders(db, accept, start - 700)).accepted, 1);
  db.updateSource('codeforces', [{ ...contest, id: 'codeforces:11' }], start - 80);
  await sendDueReminders(db, unavailable, start - 1);
  assert.equal((await sendDueReminders(db, accept, start + 1)).attempted, 0);
});

test('an unregistered token is removed without removing the schedule', async t => {
  const db = fixture(t);
  await sendDueReminders(db, async () => ({ status: 410, reason: 'Unregistered' }), start - 900);
  db.updateSource('codeforces', [{ ...contest, id: 'codeforces:11' }], start - 850);
  assert.equal(db.schedule(start - 800).contests.length, 1);
  assert.equal((await sendDueReminders(db, accept, start - 800)).attempted, 0);
});

test('a failed refresh retains the last schedule and suppresses pushes when it goes stale', async t => {
  const db = fixture(t, start - 48 * 3600);
  db.recordSourceFailure('codeforces', start - 910);
  assert.equal(db.schedule(start - 900).contests.length, 1);
  assert.equal(db.schedule(start - 900).sources[0].status, 'stale');
  assert.equal((await sendDueReminders(db, accept, start - 900)).attempted, 0);
});
