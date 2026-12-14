import { get, list, put } from '@vercel/blob';

const OPTIONS = { access: 'private', addRandomSuffix: false, allowOverwrite: true, contentType: 'application/json' };

export async function read(pathname) {
  try {
    const file = await get(pathname, { access: 'private' });
    if (!file || !file.stream) return null;
    return JSON.parse(await new Response(file.stream).text());
  } catch {
    return null;
  }
}

export async function write(pathname, value) {
  await put(pathname, JSON.stringify(value), OPTIONS);
}

export async function readAll(prefix) {
  const names = [];
  let cursor;
  do {
    const page = await list({ prefix, cursor, limit: 1000 });
    names.push(...page.blobs.map((blob) => blob.pathname));
    cursor = page.hasMore ? page.cursor : undefined;
  } while (cursor);
  return (await Promise.all(names.map(read))).filter(Boolean);
}
