import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';
import { createAPI } from './api.mjs';
import { makeAPNsSender } from './apns.mjs';
import { sendDueReminders } from './reminders.mjs';
import { feeds } from './sources.mjs';
import { ContestStore } from './store.mjs';

const dbPath = process.env.DB_PATH ?? './data/contests.sqlite';
const host = process.env.HOST ?? '127.0.0.1';
const port = Number(process.env.PORT ?? 18787);
const apns = makeAPNsSender();
mkdirSync(dirname(dbPath), { recursive: true, mode: 0o700 });
const store = new ContestStore(dbPath);
const api = createAPI(store, Boolean(apns));
const now = () => Math.floor(Date.now() / 1000);

let syncRunning = false;
let sendRunning = false;
async function syncSources() {
  if (syncRunning) return;
  syncRunning = true;
  try {
    await Promise.all(Object.entries(feeds).map(async ([platform, load]) => {
      try {
        const contests = await load();
        const time = now();
        store.updateSource(platform, contests, time);
        console.info('Synced', platform, contests.filter(contest => contest.startsAt > time).length, 'upcoming');
      } catch (error) {
        store.recordSourceFailure(platform);
        console.warn('Source', platform, error.message);
      }
    }));
    store.prune(now());
  } finally {
    syncRunning = false;
  }
}

async function deliver() {
  if (!apns || sendRunning) return;
  sendRunning = true;
  try {
    const result = await sendDueReminders(store, apns);
    if (result.attempted) console.info('Reminders accepted/attempted:', result.accepted, result.attempted);
  } catch (error) {
    console.error('Reminder dispatch:', error.message);
  } finally {
    sendRunning = false;
  }
}

api.listen(port, host, () => {
  console.info('Contest server on ' + host + ':' + port + ' (APNs ' + (apns ? 'enabled' : 'unconfigured') + ')');
});
void syncSources().catch(error => console.error('Source sync:', error.message));
setInterval(() => void syncSources().catch(error => console.error('Source sync:', error.message)), 5 * 60_000);
setInterval(() => void deliver(), 15_000);
