import { createHash } from 'node:crypto';
import { createServer } from 'node:http';
import { originalPlatforms, platforms } from './sources.mjs';

const allowedLeadMinutes = [5, 15, 30, 60];
const acceptedSubscriptionPlatforms = [...platforms, 'acwing']; // Older clients still submit AcWing.
const jsonLimit = 2048;

function respond(response, status, payload) {
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
  response.end(payload ? JSON.stringify(payload) : undefined);
}

async function readJSON(request) {
  let size = 0;
  const chunks = [];
  for await (const chunk of request.iterator({ destroyOnReturn: false })) {
    size += chunk.length;
    if (size > jsonLimit) {
      request.resume();
      return null;
    }
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8'));
  } catch {
    return null;
  }
}

function validateSubscription(data) {
  if (!data || !Array.isArray(data.platforms) || data.platforms.length > acceptedSubscriptionPlatforms.length ||
      data.platforms.some(platform => !acceptedSubscriptionPlatforms.includes(platform)) ||
      !allowedLeadMinutes.includes(data.leadMinutes)) return null;
  const selected = [...new Set(data.platforms.filter(platform => platforms.includes(platform)))];
  if (selected.length && (typeof data.token !== 'string' || !/^(?:[0-9a-f]{2}){16,128}$/i.test(data.token))) {
    return null;
  }
  return { platforms: selected, leadMinutes: data.leadMinutes, token: selected.length ? data.token.toLowerCase() : null };
}

export function createAPI(store, pushAvailable) {
  const api = createServer(async (request, response) => {
    try {
      const now = Math.floor(Date.now() / 1000);
      if (request.method === 'GET' && request.url === '/healthz') {
        respond(response, 200, { status: 'ok', pushAvailable });
      } else if (request.method === 'GET' && request.url === '/v1/contests') {
        const { contests, sources } = store.schedule(now);
        respond(response, 200, {
          contests: contests.filter(event => originalPlatforms.includes(event.platform)),
          sources: sources.filter(source => originalPlatforms.includes(source.platform)),
          pushAvailable,
        });
      } else if (request.method === 'GET' && request.url === '/v2/contests') {
        respond(response, 200, { ...store.schedule(now), pushAvailable });
      } else if (request.method === 'PUT' && request.url === '/v1/subscription') {
        const key = request.headers.authorization?.match(/^Bearer ([0-9a-f]{64})$/)?.[1];
        if (!key) return respond(response, 401, { error: 'Invalid installation key' });
        const data = validateSubscription(await readJSON(request));
        if (!data) return respond(response, 400, { error: 'Invalid reminder settings' });
        if (data.token && !pushAvailable) return respond(response, 503, { error: 'Push is not configured' });
        const installation = createHash('sha256').update(key).digest('hex');
        try {
          store.setSubscription(installation, data, now);
        } catch (error) {
          if (error.errcode !== 2067) throw error;
          return respond(response, 409, { error: 'Device token already in use' });
        }
        respond(response, 204);
      } else {
        respond(response, 404, { error: 'Not found' });
      }
    } catch (error) {
      console.error('API error:', error.message);
      if (!response.headersSent) respond(response, 500, { error: 'Internal server error' });
    }
  });
  api.requestTimeout = 12000;
  api.headersTimeout = 8000;
  return api;
}
