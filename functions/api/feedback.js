// Write-only. Read messages through the authenticated D1 dashboard.
export async function onRequest({ request, env }) {
  const reply = status => {
    const headers = { 'Cache-Control': 'no-store' };
    if (status === 405) headers['Allow'] = 'POST';
    return new Response(null, { status, headers });
  };
  if (request.method !== 'POST') return reply(405);
  if (request.headers.get('Origin') !== new URL(request.url).origin) return reply(403);
  if (request.headers.get('Content-Type')?.split(';')[0].trim().toLowerCase() !== 'application/json') return reply(415);
  if (!request.body) return reply(400);
  let data;
  try {
    const reader = request.body.getReader();
    const decoder = new TextDecoder('utf-8', { fatal: true });
    let size = 0, body = '';
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > 8192) {
        await reader.cancel();
        return reply(413);
      }
      body += decoder.decode(value, { stream: true });
    }
    data = JSON.parse(body + decoder.decode());
  } catch {
    return reply(400);
  }
  if (data?.website) return reply(204);
  const message = typeof data?.message === 'string' && data.message.trim();
  if (!message || message.length > 1200 || message.includes('\0')) return reply(400);

  try {
    // Bound bursts without storing identifiers or scanning the whole inbox.
    const result = await env.FEEDBACK.prepare(`
      INSERT INTO feedback (message)
      SELECT ?1 WHERE NOT EXISTS (
        SELECT 1 FROM (SELECT message, received_at FROM feedback ORDER BY id DESC LIMIT 10)
        WHERE message = ?1 AND received_at >= datetime('now', '-1 minute')
      ) AND NOT EXISTS (
        SELECT 1 FROM (SELECT received_at FROM feedback ORDER BY id DESC LIMIT 1 OFFSET 9)
        WHERE received_at >= datetime('now', '-1 minute')
      )`).bind(message).run();
    return reply(result.meta.changes ? 204 : 429);
  } catch {
    return reply(503);
  }
}
