/**
 * Seed helpers for the template specs: notes with groups and tags, note
 * sharing, and dates relative to the real "today" (the server runs with
 * TZ=UTC, so the UTC date is the server's local date).
 */
import { Client } from './hub';

/** Today as YYYY-MM-DD in UTC, read once at module load. */
export const TODAY: string = new Date().toISOString().slice(0, 10);

/** TODAY shifted by whole days, as YYYY-MM-DD. */
export function addDays(days: number, from: string = TODAY): string {
  const d = new Date(`${from}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

export async function createNoteFull(
  client: Client,
  o: {
    name: string;
    noteTypeId: number;
    meta?: Record<string, unknown>;
    ownerId?: number;
    groups?: number[];
    tags?: number[];
    description?: string;
    startDate?: string;
    endDate?: string;
  },
): Promise<number> {
  const body = new URLSearchParams();
  body.append('name', o.name);
  body.append('noteTypeId', String(o.noteTypeId));
  if (o.meta) body.append('Meta', JSON.stringify(o.meta));
  if (o.ownerId) body.append('ownerId', String(o.ownerId));
  if (o.description) body.append('description', o.description);
  if (o.startDate) body.append('startDate', o.startDate);
  if (o.endDate) body.append('endDate', o.endDate);
  for (const g of o.groups ?? []) body.append('groups', String(g));
  for (const t of o.tags ?? []) body.append('tags', String(t));
  const res = await client.ctx.post('/v1/note', {
    data: body.toString(),
    headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
  });
  const text = await res.text();
  if (!res.ok()) throw new Error(`creating note ${o.name} failed: ${res.status()} ${text.slice(0, 300)}`);
  const parsed = JSON.parse(text);
  return (Array.isArray(parsed) ? parsed[0] : parsed).ID as number;
}

/** Shares a note and returns its share token. */
export async function shareNote(client: Client, noteId: number): Promise<string> {
  const res = await client.postForm('/v1/note/share', { noteId });
  const text = await res.text();
  if (!res.ok()) throw new Error(`sharing note ${noteId} failed: ${res.status()} ${text.slice(0, 300)}`);
  return JSON.parse(text).shareToken as string;
}

export async function createTag(client: Client, name: string): Promise<number> {
  const res = await client.postForm('/v1/tag', { name });
  const text = await res.text();
  if (!res.ok()) throw new Error(`creating tag ${name} failed: ${res.status()} ${text.slice(0, 300)}`);
  const parsed = JSON.parse(text);
  return (Array.isArray(parsed) ? parsed[0] : parsed).ID as number;
}

/** Dates as the templates write them: "Since 2027-05-01" is "Since 1 May 2027". */
export function spoken(text: string): string {
  const months = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');
  return text.replace(/(\d{4})-(\d\d)-(\d\d)/g, (_, y, m, d) => `${Number(d)} ${months[Number(m) - 1]} ${y}`);
}
