/**
 * Fictional seed data helpers. Names are obviously made up ("Alex Example");
 * nothing here may resemble a real household.
 */
import { Client } from './hub';

type Meta = Record<string, unknown>;

async function created(res: import('@playwright/test').APIResponse, what: string): Promise<any> {
  const text = await res.text();
  if (!res.ok()) throw new Error(`creating ${what} failed: ${res.status()} ${text.slice(0, 400)}`);
  const body = JSON.parse(text);
  return Array.isArray(body) ? body[0] : body;
}

export async function createGroup(
  client: Client,
  o: { name: string; categoryId: number; meta?: Meta; ownerId?: number },
): Promise<number> {
  const form: Record<string, string | number> = { name: o.name, categoryId: o.categoryId };
  if (o.meta) form.Meta = JSON.stringify(o.meta);
  if (o.ownerId) form.ownerId = o.ownerId;
  return (await created(await client.postForm('/v1/group', form), `group ${o.name}`)).ID;
}

export async function createNote(
  client: Client,
  o: { name: string; noteTypeId?: number; meta?: Meta; ownerId?: number; startDate?: string; tags?: number[]; description?: string; resources?: number[] },
): Promise<number> {
  const form: Record<string, string | number> = { name: o.name };
  if (o.noteTypeId) form.noteTypeId = o.noteTypeId;
  if (o.meta) form.Meta = JSON.stringify(o.meta);
  if (o.ownerId) form.ownerId = o.ownerId;
  if (o.startDate) form.startDate = o.startDate;
  if (o.description) form.description = o.description;
  // A repeated key is how the form decoder takes a list.
  const body = new URLSearchParams();
  for (const [k, v] of Object.entries(form)) body.append(k, String(v));
  for (const t of o.tags ?? []) body.append('tags', String(t));
  for (const r of o.resources ?? []) body.append('resources', String(r));
  const res = await client.ctx.post('/v1/note', {
    data: body.toString(),
    headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json', 'Content-Type': 'application/x-www-form-urlencoded' },
  });
  return (await created(res, `note ${o.name}`)).ID;
}

export async function uploadResource(
  client: Client,
  o: { name: string; resourceCategoryId?: number; meta?: Meta; ownerId?: number; tags?: number[] },
): Promise<number> {
  const multipart: Record<string, string | { name: string; mimeType: string; buffer: Buffer }> = {
    resource: { name: `${o.name}.txt`, mimeType: 'text/plain', buffer: Buffer.from(`fixture ${o.name} ${Math.random()}`) },
    Name: o.name,
  };
  if (o.resourceCategoryId) multipart.ResourceCategoryId = String(o.resourceCategoryId);
  if (o.meta) multipart.Meta = JSON.stringify(o.meta);
  if (o.ownerId) multipart.OwnerId = String(o.ownerId);
  if (o.tags && o.tags.length) multipart.tags = String(o.tags[0]);
  const res = await client.ctx.post('/v1/resource', {
    multipart,
    headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json' },
  });
  const id = (await created(res, `resource ${o.name}`)).ID as number;
  if ((o.tags ?? []).length > 1) {
    for (const t of (o.tags ?? []).slice(1)) await addTag(client, 'resources', id, t);
  }
  return id;
}

export async function addTag(client: Client, entity: 'groups' | 'notes' | 'resources', id: number, tagId: number): Promise<void> {
  const res = await client.postForm(`/v1/${entity}/addTags`, { ID: id, EditedId: tagId } as any);
  if (!res.ok()) throw new Error(`tagging ${entity} ${id} failed: ${res.status()} ${await res.text()}`);
}

/** Entity names from a /v1/mrql (or saved-run) response, in result order. */
export function names(body: any): string[] {
  const out: string[] = [];
  for (const key of ['groups', 'notes', 'resources', 'items']) {
    for (const row of body?.[key] ?? []) out.push(row.Name ?? row.name);
  }
  return out;
}
