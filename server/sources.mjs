export const originalPlatforms = ['leetcode', 'codeforces', 'atcoder', 'nowcoder'];
export const platforms = [...originalPlatforms, 'luogu', 'cses'];

function contest(platform, key, title, startsAt, endsAt, url) {
  if (!title?.trim() || !Number.isSafeInteger(startsAt) ||
      !Number.isSafeInteger(endsAt) || startsAt <= 0 || endsAt <= startsAt) {
    throw new Error(platform + ' returned an invalid contest');
  }
  return { id: platform + ':' + key, platform, title: title.trim(), startsAt, endsAt, url };
}

export function parseLeetCode(response) {
  const rows = response.data?.contestUpcomingContests;
  if (response.errors?.length || !Array.isArray(rows)) {
    throw new Error('LeetCode did not return upcoming contests');
  }
  return rows.map(({ title, titleSlug, startTime, duration }) => {
    if (!/^[a-z0-9-]+$/.test(titleSlug)) throw new Error('LeetCode returned an invalid slug');
    return contest('leetcode', titleSlug, title, startTime, startTime + duration,
      'https://leetcode.cn/contest/' + titleSlug + '/');
  });
}

export function parseCodeforces(response) {
  if (response.status !== 'OK' || !Array.isArray(response.result)) {
    throw new Error('Codeforces did not return contests');
  }
  return response.result.filter(row => row.phase === 'BEFORE').map(row => {
    if (!Number.isSafeInteger(row.id)) throw new Error('Codeforces returned an invalid contest ID');
    return contest('codeforces', row.id, row.name, row.startTimeSeconds,
      row.startTimeSeconds + row.durationSeconds, 'https://codeforces.com/contest/' + row.id);
  });
}

const namedEntities = { amp: '&', quot: '"', apos: "'", lt: '<', gt: '>', nbsp: ' ' };

function decodeEntities(value) {
  return value.replace(/&(#x[0-9a-f]+|#\d+|amp|quot|apos|lt|gt|nbsp);/gi, (match, entity) => {
    if (entity[0] !== '#') return namedEntities[entity.toLowerCase()];
    const point = entity[1].toLowerCase() === 'x'
      ? Number.parseInt(entity.slice(2), 16) : Number(entity.slice(1));
    return point <= 0x10ffff ? String.fromCodePoint(point) : match;
  });
}

export function parseAtCoder(html) {
  const section = html.match(/id="contest-table-upcoming"[^>]*>([\s\S]*?)<\/table>/)?.[1];
  if (!section) throw new Error('AtCoder upcoming table is unavailable');
  return Array.from(section.matchAll(/<tr\b[^>]*>([\s\S]*?)<\/tr>/g), ([, row]) => row)
    .filter(row => /<td\b/.test(row)).map(row => {
      const cells = Array.from(row.matchAll(/<td\b[^>]*>([\s\S]*?)<\/td>/g), ([, cell]) => cell);
      const time = cells[0]?.match(/<time\b[^>]*>([\d-]+) ([\d:]+)([+-]\d{4})<\/time>/);
      const link = cells[1]?.match(/<a\b[^>]*href=["']\/contests\/([\w-]+)["'][^>]*>([\s\S]*?)<\/a>/);
      const duration = cells[2]?.trim().match(/^(\d+):(\d{2})$/);
      if (!time || !link || !duration) throw new Error('AtCoder returned an unreadable contest row');
      const startsAt = Date.parse(time[1] + 'T' + time[2] + time[3]) / 1000;
      const endsAt = startsAt + Number(duration[1]) * 3600 + Number(duration[2]) * 60;
      const title = decodeEntities(link[2].replace(/<[^>]*>/g, ''));
      return contest('atcoder', link[1], title, startsAt, endsAt, 'https://atcoder.jp/contests/' + link[1]);
    });
}

const nowCoderOrigin = 'https://ac.nowcoder.com';
const openAudience = /(?:所有|广大)(?:算法|编程)(?:竞赛)?爱好者|不限(?:学校|学籍|身份)|任何人.{0,8}(?:报名|参赛)/;
const restrictedAudience = /(?:本场(?:比赛|竞赛)?[，,:：\s]*|(?:参赛对象|报名对象)[：:\s]*)(?:仅限|只限|仅面向|只面向)\s*(?:本校|在校|受邀|获邀|邀请|指定)/;
const winterCamp = /^(\d{4})(牛客寒假算法基础集训营)\s*(\d+)$/;

function nowCoderContest(id, title, start, end) {
  if (!Number.isSafeInteger(id) || id < 1) throw new Error('NowCoder returned an invalid contest ID');
  return contest('nowcoder', id, decodeEntities(title), Math.floor(start / 1000),
    Math.floor(end / 1000), nowCoderOrigin + '/acm/contest/' + id);
}

export function parseNowCoder(html) {
  const cards = [...html.matchAll(/<div\b[^>]*class="[^"]*\bplatform-item\b[^"]*"[^>]*\bdata-json="([^"]+)"/g)];
  if (!cards.length) throw new Error('NowCoder contest cards are unavailable');
  return cards.map(([, payload]) => JSON.parse(decodeEntities(decodeEntities(payload))))
    .map(row => ({
      ...nowCoderContest(row.contestId, row.contestName, row.contestStartTime, row.contestEndTime),
      registration: { feeRequired: row.settingInfo?.needCharge, eligibility: 'check' },
      passwordRequired: row.settingInfo?.needPassword,
    }));
}

function parseNowCoderCalendar(response) {
  if (response.code !== 0 || !Array.isArray(response.data)) {
    throw new Error('NowCoder calendar is unavailable');
  }
  return response.data.filter(row => row.ojId === 0).map(row => {
    const id = row.link?.match(/^https:\/\/ac\.nowcoder\.com\/acm\/contest\/(\d+)\/?(?:\?|$)/)?.[1];
    if (!id) throw new Error('NowCoder calendar returned an invalid contest link');
    return nowCoderContest(Number(id), row.contestName, row.startTime, row.endTime);
  });
}

function parseNowCoderDetails(html) {
  const info = html.match(/window\.pageInfo\s*=\s*(\{[^\r\n]+?\});/)?.[1];
  if (!info) throw new Error('NowCoder contest details are unavailable');
  const data = JSON.parse(info);
  const description = decodeEntities((data.description ?? '').replace(/<[^>]*>/g, ' ')).replace(/\s+/g, ' ');
  return { ...data, description };
}

function applyNowCoderEligibility(event, details) {
  const { passwordRequired, ...scheduleEvent } = event;
  const description = details?.description ?? '';
  const settings = details?.settingInfo;
  const isOpen = openAudience.test(description);
  const hasPassword = settings?.needPassword ?? passwordRequired;
  if (restrictedAudience.test(description) ||
      (!isOpen && /[（(](?:校内赛|邀请赛)[）)]/.test(event.title)) ||
      (hasPassword && !isOpen)) return null;

  return {
    ...scheduleEvent,
    registration: {
      feeRequired: settings?.needCharge ?? event.registration?.feeRequired,
      eligibility: isOpen && !hasPassword ? 'open' : 'check',
    },
  };
}

function nowCoderCampRounds(anchor, details) {
  const name = anchor.title.match(winterCamp);
  if (!name || name[3] !== '1') return [];
  const dates = details?.description.match(/比赛日期\s*[:：]\s*((?:\d{1,2}月\d{1,2}日\s*[、，,]?\s*)+)/)?.[1];
  const times = details?.description.match(/比赛时间\s*[:：]\s*(\d{1,2}:\d{2})\s*[-–—至]\s*(\d{1,2}:\d{2})/);
  if (!dates || !times) return [];

  const dateList = [...dates.matchAll(/(\d{1,2})月(\d{1,2})日/g)];
  const timestamp = (year, month, day, time) => Date.parse(
    `${year}-${month.padStart(2, '0')}-${day.padStart(2, '0')}T${time.padStart(5, '0')}:00+08:00`
  ) / 1000;
  const rounds = dateList.map(([, month, day], index) => ({
    ...anchor,
    id: 'nowcoder:winter:' + name[1] + ':' + (index + 1),
    title: name[1] + name[2] + (index + 1),
    startsAt: timestamp(name[1], month, day, times[1]),
    endsAt: timestamp(name[1], month, day, times[2]),
  }));
  if (rounds[0]?.startsAt !== anchor.startsAt || rounds[0]?.endsAt !== anchor.endsAt ||
      rounds.some(round => !Number.isFinite(round.startsAt) || round.endsAt <= round.startsAt)) return [];
  return rounds.slice(1);
}

async function fetchSource(url, options = {}) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw new Error('HTTP ' + response.status);
  return response;
}

export function parseLuogu(response, now) {
  const records = response.data?.contests;
  if (response.status !== 200 || !Array.isArray(records?.result) ||
      !Number.isSafeInteger(records.perPage) || records.perPage < 1 ||
      !Number.isSafeInteger(records.count) || records.count < 0 ||
      records.result.some(row => !Number.isSafeInteger(row.startTime))) {
    throw new Error('Luogu contest list is unavailable');
  }
  const events = records.result.filter(row => row.startTime > now && [1, 2, 4].includes(row.visibility))
    .map(row => {
      if (!Number.isSafeInteger(row.id)) throw new Error('Luogu returned an invalid contest ID');
      return contest('luogu', row.id, row.name, row.startTime, row.endTime,
        'https://www.luogu.com.cn/contest/' + row.id);
    });
  return {
    events,
    pageCount: Math.ceil(records.count / records.perPage),
    allUpcoming: records.result.length > 0 && records.result.every(row => row.startTime > now),
  };
}

export function parseCSESIndex(html) {
  const entries = new Map();
  for (const section of html.split(/<h2\b[^>]*>/i).slice(1)) {
    const title = section.split(/<\/h2>/i)[0].replace(/<[^>]+>/g, '');
    const id = section.match(/href=["']\/(\d+)\/list\/?["']/i)?.[1];
    if (id) entries.set(id, { id, title: decodeEntities(title).trim(), url: 'https://cses.fi/' + id + '/list/' });
  }
  if (!entries.size) throw new Error('CSES contest list is unavailable');
  return [...entries.values()];
}

export function parseCSESContest({ id, title, url }, html) {
  // The countdown uses Unix seconds, independent of Helsinki daylight saving time.
  const start = Number(html.match(/\bvar\s+contest_start\s*=\s*(\d+)\s*;/)?.[1]);
  const end = Number(html.match(/\bvar\s+contest_end\s*=\s*(\d+)\s*;/)?.[1]);
  return { ...contest('cses', id, title, start, end, url),
    registration: { feeRequired: null, eligibility: 'check' } };
}

export const feeds = {
  async cses(now = new Date()) {
    const index = await fetchSource('https://cses.fi/contests/');
    const entries = parseCSESIndex(await index.text());
    const upcoming = [];
    // The official list is newest first. Stop after two past events to avoid crawling the archive.
    let past = 0;
    for (const entry of entries) {
      const response = await fetchSource(entry.url);
      const event = parseCSESContest(entry, await response.text());
      if (event.startsAt > now.getTime() / 1000) {
        upcoming.push(event);
        past = 0;
      } else if (++past === 2) break;
    }
    return upcoming;
  },
  async leetcode() {
    const response = await fetchSource('https://leetcode.cn/graphql/', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', Referer: 'https://leetcode.cn/contest/' },
      body: JSON.stringify({ query: 'query { contestUpcomingContests { title titleSlug startTime duration } }' }),
    });
    return parseLeetCode(await response.json());
  },
  async codeforces() {
    const response = await fetchSource('https://codeforces.com/api/contest.list?gym=false');
    return parseCodeforces(await response.json());
  },
  async atcoder() {
    const response = await fetchSource('https://atcoder.jp/contests/?lang=en');
    return parseAtCoder(await response.text());
  },
  async luogu(now = new Date()) {
    const events = new Map();
    const before = now.getTime() / 1000;
    for (let page = 1; ; page++) {
      const response = await fetchSource('https://www.luogu.com.cn/contest/list?page=' + page,
        { headers: { 'x-lentille-request': 'content-only' } });
      const listing = parseLuogu(await response.json(), before);
      for (const event of listing.events) events.set(event.id, event);
      if (page >= listing.pageCount || !listing.allUpcoming) break;
    }
    return [...events.values()];
  },
  async nowcoder(now = new Date()) {
    const seriesURL = nowCoderOrigin + '/acm/contest/vip-index';
    const schoolURL = seriesURL + '?topCategoryFilter=14';
    const chinaTime = new Date(now.getTime() + 8 * 3600_000);
    const months = Array.from({ length: 4 }, (_, offset) => {
      const month = new Date(Date.UTC(chinaTime.getUTCFullYear(), chinaTime.getUTCMonth() + offset, 1));
      return month.getUTCFullYear() + '-' + (month.getUTCMonth() + 1);
    });
    // A failed source should not replace the last complete schedule with a partial one.
    const calendars = months.map(async month => {
      const response = await fetchSource(nowCoderOrigin + '/acm/calendar/contest?month=' + month);
      return parseNowCoderCalendar(await response.json());
    });
    const categories = [seriesURL, schoolURL].map(async url => {
      const response = await fetchSource(url);
      return parseNowCoder(await response.text());
    });
    const snapshots = await Promise.all([...calendars, ...categories]);
    const candidates = new Map(snapshots.flat().map(event => [event.id, event]));
    const nowSeconds = now.getTime() / 1000;
    const eventsWithRounds = await Promise.all([...candidates.values()]
      .filter(event => event.startsAt > nowSeconds ||
        (winterCamp.test(event.title) && event.startsAt > nowSeconds - 90 * 86400))
      .map(async event => {
        const response = await fetchSource(event.url);
        const details = parseNowCoderDetails(await response.text());
        if ('nowcoder:' + details.contestId !== event.id) throw new Error('NowCoder returned mismatched contest details');
        const eligible = applyNowCoderEligibility(event, details);
        if (!eligible) return [];
        return [eligible, ...nowCoderCampRounds(eligible, details)];
      }));

    const listedRounds = new Set([...candidates.values()].map(event => event.title.replace(/\s+/g, '')));
    return eventsWithRounds.flat().filter(event => event.startsAt > nowSeconds &&
      (candidates.has(event.id) || !listedRounds.has(event.title.replace(/\s+/g, ''))))
      .map(event => {
        const round = event.title.match(winterCamp);
        return round && round[3] !== '1'
          ? { ...event, id: 'nowcoder:winter:' + round[1] + ':' + round[3] }
          : event;
      });
  },
};
