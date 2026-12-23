/**
 * A lived-in fictional household for the planning pages: the family of
 * docs/personas/mira.md, four weeks into using the hub. Dates are relative to
 * the UTC day the seed runs on.
 */
import * as zlib from 'zlib';
import { Hub, Client } from './hub';
import { createGroup, createNote } from './seed';
import { addDays, isoDay, weekdayOf, Tax } from './hub-data';

/** A small PNG with a two-colour gradient, so albums show something. */
export function picture(from: [number, number, number], to: [number, number, number], w = 240, h = 180): Buffer {
  const rows: Buffer[] = [];
  for (let y = 0; y < h; y++) {
    const row = Buffer.alloc(1 + w * 3);
    for (let x = 0; x < w; x++) {
      const t = (x + y) / (w + h);
      for (let c = 0; c < 3; c++) row[1 + x * 3 + c] = Math.round(from[c] + (to[c] - from[c]) * t);
    }
    rows.push(row);
  }
  const chunk = (type: string, data: Buffer) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const out = Buffer.alloc(8 + data.length + 4);
    out.writeUInt32BE(data.length, 0);
    body.copy(out, 4);
    out.writeUInt32BE(crc(body), 8 + data.length);
    return out;
  };
  const head = Buffer.alloc(13);
  head.writeUInt32BE(w, 0);
  head.writeUInt32BE(h, 4);
  head.set([8, 2, 0, 0, 0], 8);
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', head), chunk('IDAT', zlib.deflateSync(Buffer.concat(rows))), chunk('IEND', Buffer.alloc(0)),
  ]);
}

function crc(buf: Buffer): number {
  let c = ~0;
  for (const b of buf) {
    c ^= b;
    for (let k = 0; k < 8; k++) c = c & 1 ? (c >>> 1) ^ 0xedb88320 : c >>> 1;
  }
  return ~c >>> 0;
}

const JPEG = Buffer.from('/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06k' +
  'bl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCAAYACADASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAL/xAAUEAEAAAAA' +
  'AAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAAT/xAAUEQEAAAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCwEa0AAAAAB//Z', 'base64');

/** A small JPEG that says when it was taken, the way a camera writes it; `seed` makes it a file of its own. */
export function jpeg(taken: string | null, seed: string, big = false): Buffer {
  const u16 = (n: number) => { const b = Buffer.alloc(2); if (big) b.writeUInt16BE(n); else b.writeUInt16LE(n); return b; };
  const u32 = (n: number) => { const b = Buffer.alloc(4); if (big) b.writeUInt32BE(n); else b.writeUInt32LE(n); return b; };
  const entry = (tag: number, type: number, count: number, value: number) => Buffer.concat([u16(tag), u16(type), u32(count), u32(value)]);
  const parts: Buffer[] = [];
  if (taken) {
    const exif = Buffer.concat([
      Buffer.from('Exif\0\0'), Buffer.from(big ? 'MM' : 'II'), u16(42), u32(8),
      u16(1), entry(0x8769, 4, 1, 26), u32(0), // the first directory points to the camera's own
      u16(1), entry(0x9003, 2, 20, 44), u32(0), Buffer.from(`${`${taken.replace(/-/g, ':')} 10:11:12`.slice(0, 11)}${taken.slice(11) || '10:11:12'}\0`),
    ]);
    const head = Buffer.from([0xff, 0xe1, 0, 0]);
    head.writeUInt16BE(exif.length + 2, 2);
    parts.push(head, exif);
  }
  return Buffer.concat([JPEG.subarray(0, 2), ...parts, JPEG.subarray(2), Buffer.from(seed)]);
}

export async function uploadPicture(
  c: Client,
  o: { name: string; categoryId?: number; ownerId?: number; meta?: Record<string, unknown>; colors: [[number, number, number], [number, number, number]]; size?: [number, number] },
): Promise<number> {
  const multipart: Record<string, string | { name: string; mimeType: string; buffer: Buffer }> = {
    resource: { name: `${o.name}.png`, mimeType: 'image/png', buffer: picture(...o.colors, ...(o.size ?? [])) }, Name: o.name,
  };
  if (o.categoryId) multipart.ResourceCategoryId = String(o.categoryId);
  if (o.ownerId) multipart.OwnerId = String(o.ownerId);
  if (o.meta) multipart.Meta = JSON.stringify(o.meta);
  const res = await c.ctx.post('/v1/resource', { multipart, headers: { 'X-CSRF-Token': c.csrf, Accept: 'application/json' } });
  if (!res.ok()) throw new Error(`uploading ${o.name} failed: ${res.status()} ${await res.text()}`);
  const body = await res.json();
  return (Array.isArray(body) ? body[0] : body).ID;
}

const years = (iso: string, n: number) => {
  const [y, m, d] = iso.split('-').map(Number);
  const day = m === 2 && d === 29 ? 28 : d;
  return `${y + n}-${String(m).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
};

export async function seedMira(hub: Hub, tax: Tax) {
  const c = hub.admin;
  const today = isoDay(new Date());
  const day = (n: number) => addDays(today, n);
  const { groups: g, notes: n, resources: r } = tax;
  const ids: Record<string, number> = {};
  const person = (name: string, meta: Record<string, unknown>) => createGroup(c, { name, categoryId: g.person, meta });

  ids.mira = await person('Mira Example', { birthday: '1985-03-14', role: 'parent', emoji: '🦊' });
  ids.jonas = await person('Jonas Example', { birthday: years(day(9), 1983 - Number(day(9).slice(0, 4))), role: 'partner', emoji: '🐻' });
  ids.lena = await person('Lena Example', { birthday: '2015-05-02', role: 'child', emoji: '🐿️' });
  ids.theo = await person('Theo Example', { birthday: '2020-08-21', role: 'child', emoji: '🚀', health: { allergies: 'Peanuts' } });
  ids.helga = await person('Helga Example', { birthday: '1954-11-02', role: 'grandparent', emoji: '🌷' });

  ids.home = await createGroup(c, { name: 'Our Flat', categoryId: g.residence, meta: { kind: 'apartment', trash_days: [weekdayOf(day(1))] } });
  ids.car = await createGroup(c, { name: 'Family Car', categoryId: g.vehicle, meta: { kind: 'car', next_inspection: day(-4) } });
  ids.insurance = await createGroup(c, { name: 'Contents Insurance', categoryId: g.contract, meta: { status: 'active', billing: 'yearly', cost: 180, cancel_by: day(12), renews_on: day(40) } });
  ids.gym = await createGroup(c, { name: 'Climbing Gym', categoryId: g.contract, meta: { status: 'active', billing: 'monthly', cost: 39, cancel_by: day(-80), renews_on: day(-50) } });
  ids.trip = await createGroup(c, { name: 'Lake Holiday', categoryId: g.trip, meta: { status: 'booked', destination: 'Example Lake', starts_on: day(30), ends_on: day(37) } });

  const event = (name: string, meta: Record<string, unknown>, ownerId?: number) => createGroup(c, { name, categoryId: g.event, meta, ownerId });
  ids.shift = await event('Late shift', { kind: 'shift', date: today, time: '13:30' }, ids.jonas);
  await event('Night shifts', { kind: 'shift', date: day(3), ends_on: day(5), time: '21:00' }, ids.jonas);
  ids.dentist = await event('Dentist', { kind: 'appointment', date: today, time: '15:30', location: 'Example Street 4' }, ids.theo);
  ids.climbing = await event('Climbing', { kind: 'activity', date: day(-13), time: '17:00', repeats: 'weekly' }, ids.lena);
  await event('Eye clinic, drive Helga', { kind: 'appointment', date: day(2), time: '10:00' }, ids.mira);
  await event('Winter party at school', { kind: 'party', date: day(4), time: '16:00' });

  const todo = (name: string, meta: Record<string, unknown>, ownerId?: number) =>
    createNote(c, { name, noteTypeId: n.todo, ownerId, meta: { status: 'open', ...meta } });
  ids.form = await todo('Sign the school form', { due: today }, ids.mira);
  ids.late = await todo('Return the library books', { due: day(-3) }, ids.lena);
  ids.bedding = await todo('Change the bedding', { due: day(1), repeats: 'biweekly' }, ids.jonas);
  ids.kit = await todo('Pack the climbing kit', { due: day(1), repeats: 'weekly' }, ids.lena);
  ids.cat = await todo('Clean the litter box', { due: today, repeats: 'daily' });
  await todo('Find a new babysitter', {}, ids.mira);
  await todo('Sort the cellar', {});
  ids.done = await todo('Book the lake cabin', { status: 'done', due: day(-2), done_on: day(-2) }, ids.mira);

  await createNote(c, { name: 'Paediatrician check-up', noteTypeId: n.visit_log, ownerId: ids.theo, meta: { kind: 'doctor', follow_up: day(-2) } });

  const recipe = (name: string, items: string[], meta: Record<string, unknown> = {}) =>
    createNote(c, { name, noteTypeId: n.recipe, meta, description: `## Ingredients\n\n${items.map((i) => `- ${i}`).join('\n')}\n\n## Steps\n\n1. Cook it.\n2. Eat it.\n` });
  ids.soup = await recipe('Lentil soup', ['250 g red lentils', '2 carrots', '1 onion', 'vegetable stock'], { servings: 4, cook_minutes: 30, course: 'main' });
  ids.pasta = await recipe('Pasta with tomato sauce', ['500 g pasta', '2 tins of tomatoes', '1 onion', 'parmesan'], { servings: 4, cook_minutes: 20, course: 'main' });
  await recipe('Potato pancakes', ['1 kg potatoes', '2 eggs', '1 onion', 'apple sauce'], { servings: 4, course: 'main' });
  await recipe('Vegetable curry', ['400 ml coconut milk', '1 cauliflower', '2 carrots', 'rice'], { servings: 4, course: 'main' });

  const memory = (name: string, date: string, ownerId?: number, description?: string) =>
    createNote(c, { name, noteTypeId: n.memory, ownerId, description, meta: { date } });
  ids.moon = await memory('Theo says the moon is following us because it is lonely', years(today, -1), ids.theo);
  ids.lead = await memory('Lena\'s first lead climb', day(-20), ids.lena, 'She clipped the last one, looked down and laughed.');
  await memory('The bad holiday with the good story', years(day(-140), -1), undefined, 'Rain for six days. On the seventh the tent blew into the lake.');
  await memory('Theo lost his first tooth', day(-75), ids.theo);

  const photo = (name: string, taken: string, ownerId: number | undefined, colors: [[number, number, number], [number, number, number]]) =>
    uploadPicture(c, { name, categoryId: r.photo, ownerId, meta: { taken_on: taken }, colors });
  ids.photoClimb = await photo('On the wall', day(-20), ids.lena, [[240, 150, 80], [90, 40, 120]]);
  await photo('First snow', years(today, -2), ids.theo, [[200, 220, 240], [60, 90, 140]]);
  await photo('Tent in the lake', years(day(-140), -1), undefined, [[40, 90, 110], [170, 200, 190]]);
  await photo('Tooth gap', day(-75), ids.theo, [[250, 200, 190], [200, 80, 90]]);
  await photo('Oskar in a box', day(-9), undefined, [[230, 190, 120], [90, 60, 40]]);
  await uploadPicture(c, { name: 'Rocket drawing', categoryId: r.keepsake, ownerId: ids.theo, meta: { kind: 'artwork', date: day(-33) }, colors: [[255, 230, 90], [30, 60, 160]] });
  return { today, tax, ids };
}
