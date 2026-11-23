export async function sendDueReminders(store, send, time) {
  const now = () => time ?? Math.floor(Date.now() / 1000);
  let attempted = 0;
  let accepted = 0;
  for (const reminder of store.due(now())) {
    if (!store.claim(reminder, now())) continue;
    attempted++;
    let reply;
    try {
      reply = await send(reminder, now());
    } catch (error) {
      console.warn('APNs connection:', error.message);
      reply = { status: 503 };
    }
    if (reply.status === 200) {
      store.finish(reminder, 'sent');
      accepted++;
    } else if (reply.status === 410) {
      store.unregister(reminder, reply.timestamp ? Math.floor(reply.timestamp / 1000) : undefined);
      store.finish(reminder, 'discarded');
    } else if ([400, 404, 405, 413].includes(reply.status)) {
      console.warn('APNs rejected a reminder:', reply.status, reply.reason);
      store.finish(reminder, 'discarded');
    } else {
      console.warn('APNs will retry a reminder:', reply.status, reply.reason ?? '');
      const delay = Math.min(15 * 60, 120 * 2 ** Math.min(reminder.attempts, 3));
      store.finish(reminder, 'retry', now() + delay);
    }
  }
  return { accepted, attempted };
}
