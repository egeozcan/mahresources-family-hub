/**
 * Fictional household data for the hub specs. Every date is relative to the UTC
 * date read once when the data is built (the harness runs the server with
 * TZ=UTC), so the specs assert bucket membership with a one-day tolerance.
 */
import { Hub, runSetup, pluginStatus, enablePlugin, hostSupportsPlugin } from './hub';
import { createGroup, createNote, uploadResource } from './seed';

export const WEEKDAYS = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];

export function isoDay(d: Date): string {
  return d.toISOString().slice(0, 10);
}

export function addDays(iso: string, n: number): string {
  const d = new Date(`${iso}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return isoDay(d);
}

export function weekdayOf(iso: string): string {
  return WEEKDAYS[new Date(`${iso}T00:00:00Z`).getUTCDay()];
}

/** The same date in another year, for birthdays and yearly events. */
export function inYear(iso: string, year: number): string {
  return `${year}${iso.slice(4)}`;
}

export interface Tax {
  groups: Record<string, number>;
  notes: Record<string, number>;
  resources: Record<string, number>;
  tags: Record<string, number>;
  default_resource_category: number;
}

export interface Seeded {
  today: string;
  tax: Tax;
  ids: Record<string, number>;
}

/** Starts from a fresh hub: enables the plugin, runs setup, returns the taxonomy. */
export async function prepare(hub: Hub): Promise<Tax | undefined> {
  try {
    await enablePlugin(hub);
  } catch (err) {
    if (!String(err).includes('already enabled')) throw err;
  }
  if (!(await hostSupportsPlugin(hub))) return undefined;
  const setup = await runSetup(hub.admin);
  if (!setup.body.ok) throw new Error(`setup failed: ${JSON.stringify(setup.body).slice(0, 500)}`);
  return (await pluginStatus(hub.admin)).taxonomy as Tax;
}

/** The whole household: two or three of everything the hub reads. */
export async function seedHousehold(hub: Hub, tax: Tax): Promise<Seeded> {
  const today = isoDay(new Date());
  const c = hub.admin;
  const ids: Record<string, number> = {};

  ids.alex = await createGroup(c, {
    name: 'Alex Example', categoryId: tax.groups.person,
    meta: { birthday: inYear(addDays(today, 3), 1990), role: 'parent' },
  });
  ids.sam = await createGroup(c, {
    name: 'Sam Example', categoryId: tax.groups.person,
    meta: { birthday: inYear(addDays(today, 10), 1904), year_unknown: true, role: 'partner' },
  });
  ids.robin = await createGroup(c, {
    name: 'Robin Example', categoryId: tax.groups.person,
    meta: { birthday: inYear(addDays(today, 200), 2015), role: 'child' },
  });

  ids.home = await createGroup(c, {
    name: 'Main Home', categoryId: tax.groups.residence,
    meta: { kind: 'apartment', trash_days: [weekdayOf(addDays(today, 1))] },
  });
  ids.car = await createGroup(c, {
    name: 'Family Car', categoryId: tax.groups.vehicle,
    meta: { kind: 'car', make_model: 'Example Hatchback', next_inspection: addDays(today, -3), next_service: addDays(today, 20) },
  });

  ids.internet = await createGroup(c, {
    name: 'Internet Plan', categoryId: tax.groups.contract,
    meta: { kind: 'internet_phone', status: 'active', billing: 'monthly', cost: 40, cancel_by: addDays(today, 5) },
  });
  ids.insurance = await createGroup(c, {
    name: 'Home Insurance', categoryId: tax.groups.contract,
    meta: { kind: 'insurance', status: 'active', billing: 'yearly', cost: 120, cancel_by: addDays(today, -5) },
  });
  ids.gym = await createGroup(c, {
    name: 'Old Gym', categoryId: tax.groups.contract,
    meta: { kind: 'membership', status: 'active', billing: 'quarterly', cost: 30, cancel_by: addDays(today, -90), renews_on: addDays(today, -60) },
  });
  ids.ended = await createGroup(c, {
    name: 'Ended Phone', categoryId: tax.groups.contract,
    meta: { kind: 'internet_phone', status: 'ended', billing: 'monthly', cost: 99, cancel_by: addDays(today, -4) },
  });

  ids.anniversary = await createGroup(c, {
    name: 'Wedding Anniversary', categoryId: tax.groups.event,
    meta: { kind: 'anniversary', date: inYear(addDays(today, 7), 2015), yearly: true },
  });
  ids.party = await createGroup(c, {
    name: 'Garden Party', categoryId: tax.groups.event,
    meta: { kind: 'party', date: addDays(today, 2) },
  });
  ids.trip = await createGroup(c, {
    name: 'Lake Holiday', categoryId: tax.groups.trip,
    meta: { status: 'booked', destination: 'Example Lake', starts_on: addDays(today, 30), ends_on: addDays(today, 37) },
  });

  ids.passport = await uploadResource(c, {
    name: 'Passport', resourceCategoryId: tax.resources.id_document, ownerId: ids.alex,
    meta: { kind: 'passport', expires_on: addDays(today, 20) },
  });
  ids.oldId = await uploadResource(c, {
    name: 'Expired Card', resourceCategoryId: tax.resources.id_document, ownerId: ids.sam,
    meta: { kind: 'id_card', expires_on: addDays(today, -10) },
  });
  ids.washer = await uploadResource(c, {
    name: 'Washer Receipt', resourceCategoryId: tax.resources.receipt, ownerId: ids.home,
    meta: { amount: 499, warranty_until: addDays(today, 40) },
  });

  ids.itinerary = await createNote(c, {
    name: 'Lake Trip Plan', noteTypeId: tax.notes.itinerary, startDate: `${addDays(today, 9)}T00:00`,
    meta: { destination: 'Example Lake' },
  });
  ids.visit = await createNote(c, {
    name: 'Dentist Check-up', noteTypeId: tax.notes.visit_log, ownerId: ids.alex,
    meta: { kind: 'dentist', follow_up: addDays(today, -2) },
  });
  return { today, tax, ids };
}

/** Tagged and inbox items, which need the tag ids from setup. */
export async function seedTagged(hub: Hub, s: Seeded): Promise<void> {
  const c = hub.admin;
  const { tax, ids } = s;
  ids.pinnedNote = await createNote(c, { name: 'House Rules', noteTypeId: tax.notes.house_manual, tags: [tax.tags.important] });
  ids.pinnedFile = await uploadResource(c, { name: 'Pinned Scan', resourceCategoryId: tax.resources.manual, ownerId: ids.home, tags: [tax.tags.important] });
  ids.toFileNote = await createNote(c, { name: 'Letter To File', noteTypeId: tax.notes.memory, tags: [tax.tags.to_file] });
  ids.toFileRes = await uploadResource(c, { name: 'Scan To File', resourceCategoryId: tax.resources.keepsake, ownerId: ids.alex, tags: [tax.tags.to_file] });
  ids.gift = await createNote(c, { name: 'Secret Gift', noteTypeId: tax.notes.gift_idea, tags: [tax.tags.important] });
  ids.inboxFile = await uploadResource(c, { name: 'Unsorted Upload' });
  ids.shared = await createNote(c, { name: 'Shared Recipe', noteTypeId: tax.notes.recipe, ownerId: ids.alex });
  const res = await c.postJSON('/v1/note/share', {}, { noteId: ids.shared });
  if (!res.ok()) throw new Error(`sharing failed: ${res.status()} ${await res.text()}`);
}

/** A browser context signed in as one of the hub's API clients. */
export async function signedIn(browser: import('@playwright/test').Browser, hub: Hub, client: import('./hub').Client) {
  const state = await client.ctx.storageState();
  return browser.newContext({ storageState: state, baseURL: hub.baseURL });
}

export const HUB_PATH = '/plugins/family-hub';
