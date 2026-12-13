import { createHash, createPrivateKey, sign } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { connect } from 'node:http2';

const names = {
  leetcode: '力扣', codeforces: 'Codeforces', atcoder: 'AtCoder', nowcoder: '牛客',
  luogu: '洛谷', cses: 'CSES',
};

export function createProviderToken(keyID, teamID, privateKey, timestamp) {
  const base64 = object => Buffer.from(JSON.stringify(object)).toString('base64url');
  const message = base64({ alg: 'ES256', kid: keyID }) + '.' + base64({ iss: teamID, iat: timestamp });
  const signature = sign('sha256', Buffer.from(message), { key: privateKey, dsaEncoding: 'ieee-p1363' });
  return message + '.' + signature.toString('base64url');
}

export function makeAlert(reminder, now) {
  const remaining = Math.max(1, Math.ceil((reminder.startsAt - now) / 60));
  const title = Array.from(reminder.title).slice(0, 140).join('');
  return {
    aps: {
      alert: { title, body: names[reminder.platform] + ' · 还有 ' + remaining + ' 分钟开赛' },
      sound: 'default',
      'thread-id': reminder.platform,
    },
    contestID: reminder.id,
    contestURL: reminder.url,
  };
}

export function makeAPNsSender(env = process.env) {
  const { APNS_KEY_PATH: keyPath, APNS_KEY_ID: keyID, APNS_TEAM_ID: teamID, APNS_TOPIC: topic } = env;
  if (![keyPath, keyID, teamID, topic].some(Boolean)) return null;
  if (![keyPath, keyID, teamID, topic].every(Boolean)) {
    throw new Error('Set APNS_KEY_PATH, APNS_KEY_ID, APNS_TEAM_ID and APNS_TOPIC together');
  }
  const environment = env.APNS_ENVIRONMENT ?? 'sandbox';
  if (!['sandbox', 'production'].includes(environment)) throw new Error('Invalid APNS_ENVIRONMENT');
  const endpoint = environment === 'production' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com';
  const key = createPrivateKey(readFileSync(keyPath));
  if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails.namedCurve !== 'prime256v1') {
    throw new Error('APNs expects an ES256 private key');
  }

  let connection;
  let jwt;
  let jwtTime = 0;
  function client() {
    if (connection && !connection.closed && !connection.destroyed) return connection;
    const session = connect(endpoint);
    const forget = () => {
      if (connection === session) connection = undefined;
    };
    session.on('error', forget);
    session.on('close', forget);
    session.on('goaway', () => {
      forget();
      session.close();
    });
    connection = session;
    return session;
  }

  return (reminder, now) => new Promise((resolve, reject) => {
    if (!jwt || now - jwtTime >= 40 * 60) {
      jwt = createProviderToken(keyID, teamID, key, now);
      jwtTime = now;
    }

    const collapseID = createHash('sha256')
      .update(reminder.id + ':' + reminder.startsAt).digest('hex');
    const request = client().request({
      ':method': 'POST',
      ':path': '/3/device/' + reminder.token,
      authorization: 'bearer ' + jwt,
      'content-type': 'application/json',
      'apns-topic': topic,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-expiration': String(reminder.startsAt),
      'apns-collapse-id': collapseID,
    });

    let status;
    let body = '';
    request.setEncoding('utf8');
    request.setTimeout(8000, () => request.destroy(new Error('APNs request timed out')));
    request.on('response', headers => { status = Number(headers[':status']); });
    request.on('data', chunk => { body += chunk; });
    request.on('error', reject);
    request.on('end', () => {
      try {
        const detail = body ? JSON.parse(body) : {};
        resolve({ status, reason: detail.reason, timestamp: detail.timestamp });
      } catch (error) {
        reject(error);
      }
    });
    request.end(JSON.stringify(makeAlert(reminder, now)));
  });
}
