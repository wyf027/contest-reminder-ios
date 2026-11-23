import test from 'node:test';
import assert from 'node:assert/strict';
import {
  feeds, parseAtCoder, parseCodeforces,
  parseLeetCode, parseLuogu, parseNowCoder,
} from '../sources.mjs';
import { ContestStore } from '../store.mjs';

const nowCoderCard = value => `<div class="platform-item js-item" data-json="${JSON.stringify(value).replaceAll('"', '&amp;quot;')}"></div>`;

test('Luogu takes upcoming official and public contests and skips invitation-only entries', () => {
  const now = 1795500000;
  const rows = [1, 2, 3, 4, 5].map(visibility => ({
    id: visibility, startTime: now + 10, endTime: now + 100, name: 'Test', visibility,
  }));
  rows.push({ ...rows[0], id: 6, startTime: now - 10 });
  const listing = parseLuogu({ status: 200, data: { contests: { count: 12, perPage: 6, result: rows } } }, now);
  assert.deepEqual(listing.events.map(event => event.id), ['luogu:1', 'luogu:2', 'luogu:4']);
  assert.equal(listing.events[0].url, 'https://www.luogu.com.cn/contest/1');
  assert.equal(listing.allUpcoming, false);
  assert.equal(listing.pageCount, 2);
});

test('AtCoder converts Japan time and reads only the upcoming section', () => {
  const row = (slug, title) => `<tr><td><time>2026-11-28 21:00:00+0900</time></td>
    <td><a href="/contests/${slug}">${title}</a></td><td>01:40</td><td>~ 1999</td></tr>`;
  const html = `<div id="contest-table-upcoming"><table>${row('abc486', 'ABC &amp; Friends')}</table></div>
    <div id="contest-table-recent"><table>${row('abc485', 'Past')}</table></div>`;
  assert.deepEqual(parseAtCoder(html), [{
    id: 'atcoder:abc486', platform: 'atcoder', title: 'ABC & Friends',
    startsAt: 1795867200, endsAt: 1795873200, url: 'https://atcoder.jp/contests/abc486',
  }]);
  assert.throws(() => parseAtCoder('<title>Access denied</title>'), /AtCoder/);
});

test('Codeforces excludes past contests and keeps an official registration link', () => {
  const entry = { id: 2286, name: 'Kotlin Heroes: Practice 15', startTimeSeconds: 1796135400, durationSeconds: 25200 };
  const [contest, ...rest] = parseCodeforces({ status: 'OK', result: [
    { ...entry, phase: 'BEFORE' }, { ...entry, id: 20, phase: 'FINISHED' },
  ] });
  assert.equal(contest.url, 'https://codeforces.com/contest/2286');
  assert.equal(contest.endsAt, 1796160600);
  assert.equal(rest.length, 0);
  assert.throws(() => parseCodeforces({ status: 'FAILED' }), /Codeforces/);
});

test('LeetCode China distinguishes a valid empty list from a GraphQL error', () => {
  assert.deepEqual(parseLeetCode({ data: { contestUpcomingContests: [] } }), []);
  assert.throws(() => parseLeetCode({ errors: [{ message: 'offline' }] }), /LeetCode/);
  const [contest] = parseLeetCode({ data: { contestUpcomingContests: [{
    title: '第 530 场周赛', titleSlug: 'weekly-contest-530', startTime: 1795919400, duration: 5400,
  }] } });
  assert.equal(contest.url, 'https://leetcode.cn/contest/weekly-contest-530/');
});

test('NowCoder uses millisecond timestamps from public contest cards', () => {
  const data = {
    contestId: 144191, contestName: '牛客周赛 Round 172',
    contestStartTime: 1795950000000, contestEndTime: 1795957200000,
    settingInfo: { needCharge: false, needPassword: false },
  };
  const [contest, paid] = parseNowCoder(`<section>${nowCoderCard(data)}${nowCoderCard({
    ...data, contestId: 2, settingInfo: { needCharge: true },
  })}</section>`);
  assert.equal(contest.startsAt, 1795950000);
  assert.equal(contest.url, 'https://ac.nowcoder.com/acm/contest/144191');
  assert.equal(paid.registration.feeRequired, true);
});

test('NowCoder combines series and public school contests without duplicates', async t => {
  const schoolContest = {
    contestId: 142975, contestName: '北京信息科技大学第十八届程序设计竞赛（校外同步赛）',
    contestStartTime: Date.parse('2026-11-25T13:00:00+08:00'),
    contestEndTime: Date.parse('2026-11-25T17:00:00+08:00'),
    settingInfo: { needCharge: false, needPassword: false },
  };
  const seriesContest = { ...schoolContest, contestId: 143482, contestName: '牛客练习赛160' };
  const privateContest = { ...schoolContest, contestId: 123, settingInfo: { needPassword: true } };
  const calendarOnly = { ...schoolContest, contestId: 144200, contestName: '公开个人赛' };
  const limited = { ...schoolContest, contestId: 124, contestName: '高校邀请赛' };
  t.mock.method(globalThis, 'fetch', async url => {
    const address = new URL(url);
    if (address.pathname === '/acm/calendar/contest') {
      const row = event => ({
        ojId: 0, contestId: event.contestId + 1_000_000, contestName: event.contestName,
        link: 'https://ac.nowcoder.com/acm/contest/' + event.contestId + '?from=acm_calendar',
        startTime: event.contestStartTime, endTime: event.contestEndTime,
      });
      return Response.json({ code: 0, data: [row(schoolContest), row(calendarOnly)] });
    }
    if (/\/contest\/\d+$/.test(address.pathname)) {
      const rows = [schoolContest, seriesContest, privateContest, calendarOnly, limited];
      const event = rows.find(event => address.pathname.endsWith('/' + event.contestId));
      const description = event === limited ? '本场比赛仅限本校学生报名。'
        : event === privateContest ? '' : '本场面向所有算法竞赛爱好者。';
      return new Response(`<script>window.pageInfo = ${JSON.stringify({
        contestId: event.contestId, settingInfo: event.settingInfo, description,
      })};</script>`);
    }
    const school = address.searchParams.get('topCategoryFilter') === '14';
    const cards = school ? [schoolContest, seriesContest, privateContest, limited] : [seriesContest];
    return new Response(cards.map(nowCoderCard).join(''));
  });

  const events = await feeds.nowcoder(new Date('2026-11-23T10:00:00+08:00'));
  assert.deepEqual(events.map(event => event.id).sort(), ['nowcoder:142975', 'nowcoder:143482', 'nowcoder:144200']);
  assert.equal(events.find(event => event.id === 'nowcoder:142975').startsAt, 1795582800);
  assert.equal(events.find(event => event.id === 'nowcoder:144200').registration.eligibility, 'open');
});

test('NowCoder retains announced winter camp rounds and prefers a published event link', async t => {
  const now = new Date('2026-11-23T10:00:00+08:00');
  const camp = {
    contestId: 143814, contestName: '2027牛客寒假算法基础集训营1',
    contestStartTime: Date.parse('2027-01-27T14:00:00+08:00'),
    contestEndTime: Date.parse('2027-01-27T18:00:00+08:00'),
    settingInfo: { needCharge: true, needPassword: false },
  };
  const second = {
    ...camp, contestId: 145001, contestName: '2027牛客寒假算法基础集训营 2',
    contestStartTime: Date.parse('2027-01-29T14:00:00+08:00'),
    contestEndTime: Date.parse('2027-01-29T18:00:00+08:00'),
  };
  t.mock.method(globalThis, 'fetch', async url => {
    const path = new URL(url).pathname;
    if (path === '/acm/calendar/contest') return Response.json({ code: 0, data: [] });
    if (path === '/acm/contest/vip-index') return new Response(nowCoderCard(camp) + nowCoderCard(second));
    const event = path.endsWith('/' + camp.contestId) ? camp : second;
    return new Response(`<script>window.pageInfo = ${JSON.stringify({
      contestId: event.contestId, settingInfo: event.settingInfo,
      description: event === camp ? '<p>比赛日期：1月27日、1月29日、2月1日</p><p>比赛时间：14:00-18:00</p>' : '',
    })};</script>`);
  });

  const events = await feeds.nowcoder(now);
  const store = new ContestStore(':memory:');
  t.after(() => store.close());
  const seconds = now.getTime() / 1000;
  store.updateSource('nowcoder', events, seconds);
  const schedule = store.schedule(seconds).contests;
  assert.deepEqual(schedule.map(event => event.id), ['nowcoder:143814', 'nowcoder:winter:2027:2', 'nowcoder:winter:2027:3']);
  assert.match(schedule[1].url, /\/145001$/);
  assert.match(schedule[2].url, /\/143814$/);
  assert.deepEqual(schedule[2].registration, { feeRequired: true, eligibility: 'check' });
});
