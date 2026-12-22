# mahresources-family-hub

A [mahresources](https://github.com/egeozcan/mahresources) plugin that sets up an instance for organizing a household: people, home, vehicles, contracts, recipes, receipts, ID documents and so on. It adds a hub page that answers three questions: what is coming up, what needs attention, and who and what do we have.

![The Family hub page](docs/screenshots/hub.jpg)

All screenshots in this repository show fictional data.

## What you get

Running setup creates, in one go:

- 25 carriers: 8 group categories, 8 note types and 7 resource categories (table below). Each has a metadata schema, a section layout and a full set of display templates (detail header, card summary, avatar, hover card, list header and more), all generated from one table in the plugin.
- Relation types between the group categories (parent of, partner of, lives in, drives, covers and others), each with its inverse.
- Three functional tags: `important` (the hub's Pinned section), `to-file` (the hub's Needs attention and a saved query) and `tax` (a saved query and a Browse tile).
- Eight saved MRQL queries named "Family: ..." (contracts by cancel-by date, ID documents by expiry, receipts by warranty end, vehicles by inspection, trips by start, things to file, tax documents). They take no parameters and are found by the Cmd+K search.
- One stylesheet, written into each carrier's CSS, so the styling survives a disabled plugin.

### Carriers

| Carrier | Kind | Family | Shareable | What it is |
| --- | --- | --- | --- | --- |
| Person | group | people | | A member of the household, a relative or a friend. Birthday, role, contact details, health and sizes. |
| Residence | group | household | | A home, with meters, trash days and Wi-Fi name. |
| Vehicle | group | household | | Inspection and service dates, plate. |
| Contract | group | admin | | Insurance, utilities, subscriptions. Cost, billing, renewal, cancel-by date. |
| Institution | group | admin | | A school, doctor, authority, bank or employer. |
| Trip | group | plans | | From the first idea to the booked plan. |
| Event | group | plans | | Anniversaries, holidays, parties, appointments. |
| Project | group | plans | | Renovation, a move, a purchase. Budget and due date. |
| Recipe | note | household | yes | Servings, times, course, rating. |
| Checklist | note | household | yes | Packing, cleaning, moving, routines. |
| Shopping List | note | household | | What to buy. |
| Itinerary | note | plans | yes | A day-by-day plan, using the note's own start and end dates. |
| House Manual | note | household | yes | Wi-Fi, heating, appliances, waste, emergencies. |
| Visit Log | note | people | | Notes from a doctor, school or authority visit, with a follow-up date. |
| Memory | note | people | yes | A day, a saying, a milestone. |
| Gift Idea | note | people | | An idea for a present. The recipient is the owner. |
| ID Document | resource | admin | | Passport, ID card, licence. The holder is the owner. |
| Receipt | resource | admin | | Amount, store, warranty end. |
| Contract Document | resource | admin | | The signed paper behind a contract. |
| Medical Record | resource | people | | Report, prescription, vaccination, lab result. |
| Manual | resource | household | | An appliance or product manual. |
| Keepsake | resource | people | | Artwork, school reports, certificates. |
| Photo | resource | people | | A family photo. |

Ownership links things together: an ID document, a medical record or a gift idea is owned by its Person, and a receipt or manual by the Residence, Vehicle or Contract it belongs to.

### The hub

The hub lives at `/plugins/family-hub`. Its sections, in order:

1. Pinned: notes and files tagged `important`.
2. Quick add: one link per carrier, with its category preselected.
3. Coming up: birthdays, events, trips, contract cancel-by dates, inspections, ID document expiries, warranties, itineraries, visit follow-ups and bin day, grouped by this week, this month and later, with a month grid on wide screens.
4. Needs attention: overdue items, things tagged `to-file`, and contracts whose dates have both passed.
5. Inbox: uncategorized files and files without an owner.
6. People, Household (residences, vehicles, contracts with the monthly total), Shared publicly, Recently added, Browse (a tile with a count for every carrier).

A person filter narrows Coming up and Needs attention. `/plugins/family-hub/upcoming` shows the next 12 months. A small "Family" block in the global sidebar links to the hub and the main lists. Every generated detail header carries a breadcrumb back to the hub and to the filtered list. You may want to set `/plugins/family-hub` as your browser start page.

![A contract detail page](docs/screenshots/detail_contract.jpg)

![The contracts list with its overview](docs/screenshots/list_contracts.jpg)

## Install

You need a mahresources build that includes the Lua saved-query API (`mah.db.create_saved_mrql_query` and its siblings) and the relation-type list and get APIs. On an older build the plugin loads, but setup refuses with "this mahresources is too old; update it first" and creates nothing. The hub and `GET /v1/plugins/family-hub/api/status` say the host is too old.

1. In the plugin manager, install from the git URL `https://github.com/egeozcan/mahresources-family-hub`. Git install must be allowed on the server (https is allowed by default).
2. Enable the plugin and approve its capabilities: `db:read`, `db:write`, `kv`, `api`, `pages`, `render` and `inject`.
3. Sign in as an administrator and open `/plugins/family-hub`. Until setup has run, the page shows a "Set up Family hub" button. Click it. Setup takes a few seconds and reports what it created. The same action is `POST /v1/plugins/family-hub/api/setup`.

A later plugin version that widens the capabilities waits for an administrator to approve the update.

Setup needs an administrator. Everyone else sees the hub once it has run; with the setup missing they see a notice asking an administrator to run it.

## Upgrading

Setup is idempotent. Run it again after updating the plugin. Setup records the plugin version it ran under, and after an update the hub shows administrators "Family hub was updated; run setup again" with a setup button:

- A re-run with nothing to change changes nothing.
- The plugin keeps a ledger (in its key-value store) of a hash of every field it wrote. On a re-run it rewrites a field only when the field is empty or still equals what the plugin last wrote. A field you edited is left alone and reported as "kept (customized)".
- An existing category or note type with the same name that the plugin did not create is adopted: only its empty fields are filled.
- A saved query you edited is kept. One whose text still equals what the plugin wrote is updated.
- Reset: administrators get a collapsed "Administration" footer at the bottom of the hub with a Reset templates button (it asks to confirm, and a checkbox also resets the field schemas). The same thing as an API call: `POST /v1/plugins/family-hub/api/reset` (administrator only) rewrites the bundled templates over your edits. With `{"include_schemas": true}` it also rewrites the metadata schemas and the saved queries. Use it to get back to the bundled version.
- If the plugin's key-value store is wiped, the ledger is gone. Every non-empty field then counts as customized, and only Reset applies bundled updates.

## Feature matrix

| mahresources feature | Where Family hub uses it |
| --- | --- |
| Metadata schemas with enums, dates, money | Every carrier. Dates, statuses and money drive badges, the hub and the saved queries. |
| Section configuration | Metadata JSON hidden on all carriers. The native Relations panel is off on group carriers because their footer renders `[relations]`. |
| Template slots (header, sidebar, summary, avatar, hover card, panel summary, MRQL result, cell, lightbox, list header, detail footer) | Generated for all 25 carriers. |
| Inline editing (`[meta editable]`, `[pills]`, `[datetime]`) | The facts grid of every detail header. The five shareable note types keep their editors in the sidebar, because their public header is read-only. |
| `[mrql]`, `[lazy]`, `[tabs]`, `[similar]` | Detail footers (documents, notes, photos, ID documents). |
| `[relations]` and typed relation types | Group footers and the Person tabs. |
| `[conditional]`, `[calc]`, value formats (`relative`, `age`, `currency`, `duration`) | Headers: ages, yearly cost, remaining budget, "since" lines. |
| Plugin shortcodes | `due` (countdown badge) and `list-overview` (list header summary). |
| Saved MRQL queries | Eight "Family: ..." queries. |
| Tags | `important`, `to-file`, `tax`. |
| `ApplyTemplatesToShares` and custom header CSS | The five shareable note types render a public-safe header on share pages. |
| Auto-detect rules | Optional: the "Auto-categorize photos" setting files JPEG and HEIC images as Photo. Off by default, and it also catches photographed receipts. Toggling the setting takes effect on the next setup run, which writes or clears the rules on the Photo category (a rule you edited yourself is kept). |
| Plugin pages, sidebar injection, kv, plugin API | The hub, the upcoming page, the sidebar block, the ledger, setup and reset. |
| Native note start and end dates | Itinerary and Visit Log. |

Query cost of each generated slot is in [docs/costs.md](docs/costs.md).

## Things to know

- Sensitive meta is visible to everyone who can open the entity. Health details, blood type, insurance numbers, customer numbers, VINs and meter readings are kept out of cards, hover cards and shared note headers, but anyone signed in who can open a Person or a Contract sees them on its detail page. Only share pages hide them.
- Gift ideas are not secret. A Gift Idea shows on the hub's lists and in search like any note, and the recipient can open it if they can open notes. The hub's Pinned section leaves gift ideas out, nothing more.
- A shared note's title and description are public. Setup styles the five shareable note types so the header shows only public-safe facts, but sharing publishes the whole note, so name shared notes accordingly. Shopping lists are not shareable here, because anyone with the link can tick items.
- Run setup when nobody is mid-edit. Setup updates categories and note types, and on Postgres it waits for running updates to finish (up to a few seconds). A carrier that times out is reported as failed, and a re-run finishes it.
- Edits to note-type templates, made by editors through the UI, show as "kept (customized)" at the next setup. Only Reset restores the bundled version.
- Version-aware expiry is v2. A replaced passport keeps its old `expires_on` until someone edits it.
- Attention is pull-only. There are no notifications or schedules; the hub helps only when someone opens it.
- Money is formatted as EUR and the time zone for ages is Europe/Berlin. Both are constants at the top of `src/00-manifest.lua`. Change them, rebuild and re-run setup.
- Notes and files outside the 25 carriers have no breadcrumb. The Inbox section and the sidebar block are the way back to the hub.

### Deliberate omissions

- Series and `[adjacent]`: households rarely have ordered sets.
- `[pivot]`: the contract summary covers it.
- Scheduled jobs and outbound HTTP: attention is pull-only by design.
- Seeded note blocks: a note type cannot predefine blocks, so Checklist and Shopping List show a hint to add a Todos block.
- A birthday is recorded on the Person only, so the Event category does not duplicate it.
- No derived notice-period date for contracts: MRQL cannot compute one, so the hub and the saved queries would disagree. Contracts use one explicit `cancel_by` date.

### When the plugin is disabled

The generated templates and the stylesheet live in the categories, so cards, headers and share pages keep their layout. What goes away is everything that needs the plugin VM: the `due` badges and list overviews render empty, the hub and upcoming pages and the sidebar block disappear, and the setup and reset endpoints stop answering. Re-enable the plugin to get them back.

## Tests and development

`plugin.lua` is built from `src/*.lua`. Never edit it by hand: the built file is committed because git install needs it, and CI fails when it is stale.

    sh scripts/build.sh           # rebuild plugin.lua
    sh scripts/build.sh --check   # fail when plugin.lua is stale
    luacheck plugin.lua src tests/lua
    sh scripts/test-lua.sh        # Lua unit tests (any Lua 5.1 or newer)
    sh scripts/check-privacy.sh   # no names, hosts or private addresses in the tree
    npm install
    npx playwright test           # end-to-end

The end-to-end suite starts its own ephemeral mahresources, with auth on, an administrator and an editor. It needs a mahresources binary that has the Lua saved-query API:

    MAHRESOURCES_BIN=/path/to/mahresources npx playwright test

- `MAHRESOURCES_CWD` is the directory the server runs in, if the binary needs its templates relative to it. It defaults to the binary's own directory.
- Specs that need the new host APIs skip themselves on an older binary, and `old-host.spec.ts` runs instead.
- To run on Postgres, start a container and name it:
  `docker run -d --rm --name fh-pg -e POSTGRES_PASSWORD=pw -p 55433:5432 postgres:16`, then
  `FH_TEST_PG_CONTAINER=fh-pg FH_TEST_PG_PORT=55433 MAHRESOURCES_BIN=... npx playwright test`.
  Each hub gets its own fresh database. Alternatively `FH_TEST_PG_DSN` names one empty database, for a single spec file.
- `npx playwright test -c playwright.visual.config.ts` with `VISUAL_OUT=<dir>` writes screenshots of the hub and one page per carrier family, at 1280 and 390 pixels, from a fictional household.

The Lua tests cover the date math, the rules, setup, the generated templates and their query costs, and loading the built file twice. [docs/architecture.md](docs/architecture.md) describes the layout.

### Contributing

- Edit `src/*.lua`, then run `sh scripts/build.sh` and commit the rebuilt `plugin.lua`.
- Keep top-level code pure: the host runs the file at discovery and again at load. State lives under `FH.*`.
- Generated templates use built-in shortcodes first. A plugin shortcode goes only in detail headers, list headers and the hub, never on cards. Add to [docs/costs.md](docs/costs.md) when a change adds a query.
- Use fictional data only: names like "Alex Example", the `example.org` domain, no real hosts or addresses. `scripts/check-privacy.sh` enforces part of this.
- Run the Lua tests, luacheck and the end-to-end suite before sending a change.

## License

AGPL, see LICENSE.
