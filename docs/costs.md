# Query costs of the generated template slots

Every slot the generator writes (`FH.templates.for_carrier`) is rendered by the host's
shortcode engine. Some shortcodes run a database query when the page renders, some
call into the plugin VM, and some defer their work until the reader asks. This page
lists what each carrier spends and the budgets the generator keeps.

## What costs what

The host charges a page-query budget per render. Identical queries within one render
are cached and charged once.

| Shortcode | Cost when the page renders |
|---|---|
| `[mrql]`, `[calendar]`, `[chart]`, `[pivot]`, `[adjacent]`, `[similar]`, `[using]` | 1 query unit each. `[calendar]` costs 2 above 100 entities. |
| `[conditional mrql=...]` | 1 query unit. |
| `[relations kind=...]` | 1 per kind listed. A bare `[relations]` or `kind="links"` costs 2 on a resource or note and 3 on a group. Typed relations on a group cost 1, plus 1 if a top-level `[item]` or `[calc]` reads the far entity's Meta or description. |
| `[lazy]`, `[tab ... lazy="true"]` | 0 at render. The cost moves to a later fetch, made only when the reader opens it. |
| `[meta]`, `[property]`, `[datetime]`, `[pills]`, `[conditional path=...]`, `[calc]`, `[link]` | 0. They read the entity already in hand. |
| `[plugin:family-hub:due]` | One serialized plugin VM call, no database query. |
| `[plugin:family-hub:list-overview]` | One VM call, plus one `mah.db.mrql_query` per rule of the carrier. A contract list adds one grouped summary query. |

The tables below count shortcodes, which is what the budgets bound. A deferred
shortcode is still counted, so the figure is the most a reader can trigger on one
page. The "deferred" column says how many of those wait behind a lazy block.

## Budgets

| Surface | Budget | Enforced by |
|---|---|---|
| Person detail page | at most 6 query shortcodes | `tests/lua/costs_test.lua` |
| Every other detail page | at most 4 query shortcodes | `tests/lua/costs_test.lua` |
| List header | at most 3 queries, counting the list-overview queries | `tests/lua/costs_test.lua` |
| Due badges in one header | at most 3 | `tests/lua/costs_test.lua` |
| Card, panel, avatar, hover card, MRQL result, cell, lightbox | no plugin shortcode, no query shortcode that depends on the row | `tests/lua/costs_test.lua`, `tests/e2e/lint.spec.ts` |

A detail page is the header, the sidebar (shareable notes only) and the footer added
together. Person goes over 4 because its footer is a tab set (ID documents, photos and
notes, relations); five of its six shortcodes sit in a lazy tab, so a Person page
runs one query when it opens.

## Per carrier

The rows below are generated from the slots themselves. `tests/lua/costs_test.lua`
fails when a row here no longer matches, and `lua tests/lua/costs_test.lua --table`
prints the current table.

| Carrier | Detail query shortcodes | Of which deferred | Detail plugin calls | Due badges | List header query shortcodes | List-overview queries |
|---|---|---|---|---|---|---|
| person | 6 | 5 | 1 | 1 | 1 | 1 |
| residence | 3 | 2 | 0 | 0 | 1 | 0 |
| vehicle | 3 | 2 | 2 | 2 | 1 | 2 |
| contract | 3 | 2 | 1 | 1 | 1 | 2 |
| institution | 3 | 1 | 0 | 0 | 1 | 0 |
| trip | 3 | 2 | 1 | 1 | 2 | 1 |
| event | 3 | 2 | 1 | 1 | 2 | 1 |
| project | 3 | 2 | 1 | 1 | 2 | 1 |
| todo | 1 | 0 | 1 | 1 | 1 | 1 |
| week_plan | 1 | 0 | 0 | 0 | 1 | 0 |
| recipe | 1 | 0 | 0 | 0 | 1 | 0 |
| checklist | 1 | 0 | 0 | 0 | 1 | 0 |
| shopping_list | 1 | 0 | 0 | 0 | 1 | 0 |
| itinerary | 1 | 0 | 1 | 1 | 1 | 1 |
| house_manual | 1 | 0 | 0 | 0 | 1 | 0 |
| visit_log | 1 | 0 | 1 | 1 | 1 | 1 |
| memory | 1 | 0 | 0 | 0 | 3 | 0 |
| gift_idea | 1 | 0 | 0 | 0 | 1 | 0 |
| id_document | 1 | 0 | 1 | 1 | 1 | 1 |
| receipt | 1 | 0 | 1 | 1 | 1 | 1 |
| contract_document | 1 | 0 | 0 | 0 | 1 | 0 |
| medical_record | 1 | 0 | 1 | 1 | 2 | 1 |
| manual | 1 | 0 | 0 | 0 | 1 | 0 |
| keepsake | 1 | 0 | 0 | 0 | 1 | 0 |
| photo | 2 | 0 | 0 | 0 | 1 | 0 |

## Notes

- The Person detail count is one eager ID-documents query plus the lazy tabs.
- Group footers are Related (`[relations]`), then a lazy Documents list and a lazy
  Notes list. Institution replaces the Notes list with a "Notes about this"
  `[relations kind="notes"]` section.
- A list header always carries one count query (`COUNT() AS n`). Trip and Event add
  a `[calendar]`, Memory adds a `[calendar]` plus a "Latest 12" `[mrql]`, Medical
  adds a `[calendar]`, and Project adds a `[chart]`. Medical has no "Latest 12" so
  its next-due overview fits the budget of three.
- Contract and Vehicle list overviews run two queries each (the rule plus the
  monthly-total summary for Contract, two rules for Vehicle). Person, Event, Trip,
  Project, ID document, Receipt, Medical record, Visit log and Itinerary run one.
- The Contract overview lists two date rules, cancel-by and renews-on, from one
  query: the renewal rule is folded into the cancel-by rule (`fold_into` in
  `src/13-rules.lua`), and the rows are sorted into their two sections in Lua.
  A third query would put the contract list header over its budget.
- The Person footer does not list medical records with a next-due date: it is
  already at its budget of six query shortcodes, so next-due shows in the Medical
  list header overview only.
- Photo detail adds one `[similar]`.
