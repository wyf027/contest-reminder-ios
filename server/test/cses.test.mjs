import test from 'node:test';
import assert from 'node:assert/strict';
import { feeds, parseCSESContest, parseCSESIndex } from '../sources.mjs';
import { makeAlert } from '../apns.mjs';

const index = '<h2>Open &amp; Mirror</h2><p><a href="/676/list/" class="icon go">Go to contest</a></p>';
const detail = 'var contest_start = 1792965600; var contest_end = 1794175200;';

test('CSES uses official timestamps, deduplicates entries and ignores finished contests', async t => {
  t.mock.method(globalThis, 'fetch', async url => {
    if (url === 'https://cses.fi/contests/') return new Response(index + index);
    assert.equal(url, 'https://cses.fi/676/list/');
    return new Response(detail);
  });
  const events = await feeds.cses(new Date('2026-10-01'));
  assert.equal(events.length, 1);
  const [event] = events;
  assert.equal(event.id, 'cses:676');
  assert.equal(event.title, 'Open & Mirror');
  assert.equal(event.startsAt, 1792965600);
  assert.equal(event.endsAt, 1794175200);
  assert.match(makeAlert(event, event.startsAt - 900).aps.alert.body, /^CSES/);
  assert.deepEqual(await feeds.cses(new Date('2026-12-01')), []);
});

test('CSES rejects changed markup and offsite links to preserve cached schedule', () => {
  assert.throws(() => parseCSESIndex(index.replace('/676/', 'https://example.org/676/')));
  assert.throws(() => parseCSESContest(parseCSESIndex(index)[0], '<p>Unavailable</p>'));
});
