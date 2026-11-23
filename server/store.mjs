import { DatabaseSync } from 'node:sqlite';

const freshFor = 12 * 3600;
const retention = 30 * 86400;

export class ContestStore {
  constructor(path) {
    this.db = new DatabaseSync(path);
    this.db.exec(`
      PRAGMA journal_mode = WAL;
      PRAGMA busy_timeout = 5000;
      CREATE TABLE IF NOT EXISTS sources (
        platform TEXT PRIMARY KEY,
        last_success INTEGER,
        status TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS contests (
        id TEXT PRIMARY KEY,
        platform TEXT NOT NULL,
        title TEXT NOT NULL,
        starts_at INTEGER NOT NULL,
        ends_at INTEGER NOT NULL,
        url TEXT NOT NULL,
        registration TEXT
      );
      CREATE INDEX IF NOT EXISTS contests_platform_start ON contests(platform, starts_at);
      CREATE TABLE IF NOT EXISTS subscriptions (
        installation TEXT PRIMARY KEY,
        token TEXT,
        platforms TEXT NOT NULL,
        lead_minutes INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
      CREATE UNIQUE INDEX IF NOT EXISTS subscriptions_token ON subscriptions(token) WHERE token IS NOT NULL;
      CREATE TABLE IF NOT EXISTS deliveries (
        installation TEXT NOT NULL,
        contest_id TEXT NOT NULL,
        starts_at INTEGER NOT NULL,
        attempts INTEGER NOT NULL,
        next_attempt INTEGER NOT NULL,
        state TEXT NOT NULL,
        PRIMARY KEY (installation, contest_id, starts_at)
      );
      CREATE INDEX IF NOT EXISTS deliveries_start ON deliveries(starts_at);
    `);
    if (!this.db.prepare('PRAGMA table_info(contests)').all().some(column => column.name === 'registration')) {
      this.db.exec('ALTER TABLE contests ADD COLUMN registration TEXT');
    }
    this.db.exec(`
      BEGIN IMMEDIATE;
      DELETE FROM contests WHERE platform = 'acwing';
      DELETE FROM sources WHERE platform = 'acwing';
      COMMIT;
    `);
  }

  close() {
    this.db.close();
  }

  updateSource(platform, contests, now) {
    const insert = this.db.prepare(`
      INSERT INTO contests (id, platform, title, starts_at, ends_at, url, registration)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `);
    this.db.exec('BEGIN IMMEDIATE');
    try {
      this.db.prepare('DELETE FROM contests WHERE platform = ?').run(platform);
      for (const event of contests) {
        if (event.startsAt <= now) continue;
        insert.run(event.id, platform, event.title, event.startsAt, event.endsAt, event.url,
          event.registration ? JSON.stringify(event.registration) : null);
      }
      this.db.prepare(`
        INSERT INTO sources VALUES (?, ?, 'ok')
        ON CONFLICT(platform) DO UPDATE SET last_success = excluded.last_success, status = 'ok'
      `).run(platform, now);
      this.db.exec('COMMIT');
    } catch (error) {
      this.db.exec('ROLLBACK');
      throw error;
    }
  }

  recordSourceFailure(platform) {
    this.db.prepare(`
      INSERT INTO sources VALUES (?, NULL, 'stale')
      ON CONFLICT(platform) DO UPDATE SET status = 'stale'
    `).run(platform);
  }

  schedule(now) {
    const contests = this.db.prepare(`
      SELECT id, platform, title, starts_at AS startsAt, ends_at AS endsAt, url, registration
      FROM contests WHERE starts_at > ? ORDER BY starts_at, id
    `).all(now).map(({ registration, ...event }) =>
      registration ? { ...event, registration: JSON.parse(registration) } : event);
    const sources = this.db.prepare(`
      SELECT platform, last_success AS lastSuccess,
        CASE WHEN last_success IS NULL OR last_success < ? THEN 'stale' ELSE status END AS status
        FROM sources ORDER BY platform
    `).all(now - freshFor);
    return { contests, sources };
  }

  setSubscription(installation, { token, platforms, leadMinutes }, now) {
    this.db.prepare(`
      INSERT INTO subscriptions VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(installation) DO UPDATE SET token = excluded.token,
        platforms = excluded.platforms, lead_minutes = excluded.lead_minutes, updated_at = excluded.updated_at
    `).run(installation, token, JSON.stringify(platforms), leadMinutes, now);
  }

  due(now) {
    return this.db.prepare(`
      SELECT s.installation, s.token, s.updated_at AS tokenUpdatedAt,
        c.id, c.platform, c.title, c.starts_at AS startsAt, c.url, COALESCE(d.attempts, 0) AS attempts
      FROM contests c
      JOIN sources f ON c.platform = f.platform AND f.last_success >= ?
      JOIN subscriptions s ON s.token IS NOT NULL AND c.starts_at <= ? + s.lead_minutes * 60
      JOIN json_each(s.platforms) p ON p.value = c.platform
      LEFT JOIN deliveries d ON d.installation = s.installation AND d.contest_id = c.id AND d.starts_at = c.starts_at
      WHERE c.starts_at > ? AND (d.state IS NULL OR (d.state = 'retry' AND d.next_attempt <= ?))
      ORDER BY c.starts_at, d.attempts LIMIT 100
    `).all(now - freshFor, now, now, now);
  }

  claim(reminder, now) {
    // Recheck before sending in case a prior APNs request allowed an update to run.
    return this.db.prepare(`
      INSERT INTO deliveries
      SELECT ?, ?, ?, 1, ?, 'retry'
      WHERE EXISTS (
        SELECT 1 FROM subscriptions s JOIN json_each(s.platforms) p
        JOIN contests c ON c.platform = p.value
        JOIN sources f ON c.platform = f.platform
        WHERE s.installation = ? AND s.token = ? AND f.last_success >= ?
          AND c.id = ? AND c.starts_at = ? AND c.starts_at > ? AND c.starts_at <= ? + s.lead_minutes * 60
      )
      ON CONFLICT(installation, contest_id, starts_at) DO UPDATE SET
        attempts = deliveries.attempts + 1, next_attempt = excluded.next_attempt
      WHERE deliveries.state = 'retry' AND deliveries.next_attempt <= ?
    `).run(reminder.installation, reminder.id, reminder.startsAt, now + 60,
      reminder.installation, reminder.token, now - freshFor, reminder.id, reminder.startsAt,
      now, now, now).changes === 1;
  }

  finish(reminder, state, nextAttempt = 0) {
    this.db.prepare(`
      UPDATE deliveries SET state = ?, next_attempt = ?
      WHERE installation = ? AND contest_id = ? AND starts_at = ?
    `).run(state, nextAttempt, reminder.installation, reminder.id, reminder.startsAt);
  }

  unregister(reminder, invalidatedAt) {
    this.db.prepare(`
      UPDATE subscriptions SET token = NULL WHERE installation = ? AND token = ? AND updated_at <= ?
    `).run(reminder.installation, reminder.token, invalidatedAt ?? reminder.tokenUpdatedAt);
  }

  prune(now) {
    this.db.prepare('DELETE FROM deliveries WHERE starts_at < ?').run(now - retention);
    this.db.prepare('DELETE FROM contests WHERE starts_at < ?').run(now - retention);
  }
}
