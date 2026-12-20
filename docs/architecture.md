# Architecture

`plugin.lua` is generated: `scripts/build.sh` concatenates `src/*.lua` in
filename order, wrapping each file in `do ... end` so file-level locals never
collide. All shared state lives in the global `FH` table. Top-level code must
be pure because the host runs the file at discovery and again at load; data
tables are reset with `= {}` on each load (the double-load test enforces it).
The host is gopher-lua (Lua 5.1 semantics: no require, load, dofile or os).

## Files

| File | Owner | Purpose |
| --- | --- | --- |
| 00-manifest | A | `plugin` table, `FH.NAME/VERSION/CURRENCY/TZ`, kv key names |
| 10-core | A | `FH.util`, `FH.json`, `FH.dates`, `FH.core` helpers |
| 11-taxonomy | A | `FH.carriers`, `FH.carrier[key]`, field constructors, relation types, tags |
| 12-schema | A | `FH.schema.build(spec)`, `FH.schema.section_config(spec)` |
| 13-rules | A | `FH.RULES`, `FH.rules.*` MRQL builders, `FH.SAVED_QUERIES` |
| 14-css | A | `FH.css.base/build/share` |
| 20-setup | A | `FH.setup` (run, reset, status, rules_report) |
| 30-templates | B | `FH.templates.for_carrier`, `FH.templates.register` |
| 40-hub | C | `FH.hub.register` |
| 90-init | A | `init()`, the API endpoints |

## Contracts for lanes B and C

### Carrier spec (`FH.carriers`, ordered; `FH.carrier[key]`)

Fields: `key`, `kind` (`group`, `note`, `resource`), `name`, `plural`, `emoji`,
`family` (`people|household|admin|plans`), `description`, `fields`, `hub`,
`shareable`, `section_config`. Field fields: `key`, `label`, `type`, `format`,
`options`, `fields`, `card`, `key_fact`, `sensitive`, `description`, `min`,
`max`, `max_length`, `money`. Helpers: `FH.carrier_card_fields(spec)`,
`FH.carrier_key_facts(spec)`, `FH.carrier_field(spec, key)`.

Keys: groups person, residence, vehicle, contract, institution, trip, event,
project; notes recipe, checklist, shopping_list, itinerary, house_manual,
visit_log, memory, gift_idea; resources id_document, receipt,
contract_document, medical_record, manual, keepsake, photo. Shareable notes:
recipe, checklist, itinerary, house_manual, memory.

### kv keys

- `cfg_taxonomy`: `{version, plugin_version (FH.VERSION, stamped only by a setup run whose carriers all succeeded; status.outdated when it differs), groups{key=id}, notes{key=id}, resources{key=id},
  tags{important,to_file,tax}, relation_types{key=id, including back_key},
  saved_queries{key=id}, default_resource_category, setup_at}`. Read it with
  `FH.core.taxonomy()` and look a carrier up with `FH.core.carrier_id(tax, key)`.
- `ledger`: `{["category:ID"]={field=sha256}}`, also `note_type:ID`,
  `resource_category:ID`, `saved_query:ID`. A managed field is overwritten only
  when empty, when its hash equals the ledger hash, or when forced by reset.

### Slots (lane B)

`FH.templates.for_carrier(spec, tax)` is pure and returns a table of slot
field name to template text: `custom_header`, `custom_sidebar`,
`custom_summary`, `custom_avatar`, `custom_hover_card`, `custom_list_header`,
`custom_panel_summary`, `custom_mrql_result`, `custom_detail_footer` (all
kinds), `custom_cell`, `custom_lightbox` (resources), plus `_css` companions.
`custom_css` is appended after `FH.css.build(spec)`. For a shareable note,
`custom_header_css` is appended after `FH.css.share(spec)`. Unknown or
wrong-kind names are ignored and reported in `fields.ignored`.
`FH.templates.register()` runs from `init()` and registers shortcodes.

### Hub (lane C)

`FH.hub.register()` runs from `init()`. Use `FH.RULES`, `FH.rules.window_query`,
`coming_up_query`, `overdue_query`, `all_query`, `FH.dates.*` (`window`,
`bucket`, `countdown`, `relative_text`, `next_birthday`, `age_on`, `lit`), and
`FH.core.new_url/list_url/entity_url/mrql_url` for links. Meta dates follow the
rule `meta.x != "" AND meta.x >= "<from>" AND meta.x < "<to-exclusive>"`.
Saved queries are named `FH.SAVED_PREFIX .. name` ("Family: ").
A rule with `overview_only` (`contract_renewal`, `medical_next_due`) feeds only the list-header
overviews and has no hub section; one with `fold_into` shares its host rule's overview query.

### CSS vocabulary

Classes are defined in `src/14-css.lua`: fh-card, fh-family-*, fh-crumb,
fh-title-row, fh-avatar, fh-facts, fh-fact, fh-pill--*, fh-due--*, fh-chip,
fh-muted, fh-actions, fh-btn, fh-notice, fh-list, fh-item, fh-grid, fh-tile,
fh-hub, fh-section, fh-month, fh-sr-only. The share stylesheet scopes every
rule under `.fh-share` and uses no `url()`, `@import` or color-scheme query.

## Setup

Phase 1 finds or creates the 23 shells, tags and relation types (by exact name
and category pair) and caches ids in `cfg_taxonomy`. Phase 2 patches each
carrier in one `mah.db.transaction`, ledger update included. Saved queries come
last. A host without `list_saved_mrql_queries` or `list_relation_types` is
refused with "this mahresources is too old; update it first".

## Endpoints (under `/v1/plugins/family-hub/`)

- `GET api/status`: any user.
- `POST api/setup`, `POST api/reset` (body `{include_schemas:true}` optional):
  administrators only.
- `GET api/rules?today=YYYY-MM-DD`: administrators only; diagnostic.

## Tests

- `sh scripts/test-lua.sh`: Lua unit tests (dates, core, setup, double load,
  Lua 5.1 compatibility) against an in-memory fake host.
- `npx playwright test`: end-to-end against an ephemeral server. Specs that
  need the saved-query and relation-type APIs skip themselves on an older host;
  `old-host.spec.ts` runs only on one.
