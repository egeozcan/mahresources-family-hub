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
| `[plugin:family-hub:recipe-allergies]` | One VM call with up to four queries: the people, the recipe, and the dinners of the coming days with the recipes they name; and one for its photos when its ingredients or its steps are not written down. |
| `[plugin:family-hub:album]` | One VM call and one query, on a Person page. |
| `[plugin:family-hub:kin]` | One VM call, on a Person page: the people in one query, and the ties between them, one read for each 100 of them (each couple counts twice). Nothing on a host without `mah.db.list_group_relations`. |
| `[plugin:family-hub:who]` | One VM call and three queries, on a Memory page: the note, the people, and who is linked to it. |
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
| person | 6 | 5 | 3 | 1 | 1 | 1 |
| residence | 3 | 2 | 0 | 0 | 1 | 0 |
| vehicle | 3 | 2 | 2 | 2 | 1 | 2 |
| contract | 3 | 2 | 1 | 1 | 1 | 2 |
| institution | 3 | 1 | 0 | 0 | 1 | 0 |
| trip | 3 | 2 | 1 | 1 | 2 | 1 |
| event | 4 | 2 | 1 | 1 | 2 | 1 |
| project | 3 | 2 | 1 | 1 | 2 | 1 |
| todo | 1 | 0 | 1 | 1 | 1 | 1 |
| week_plan | 1 | 0 | 0 | 0 | 1 | 0 |
| recipe | 2 | 0 | 1 | 0 | 1 | 0 |
| checklist | 1 | 0 | 0 | 0 | 1 | 0 |
| shopping_list | 1 | 0 | 0 | 0 | 1 | 0 |
| itinerary | 1 | 0 | 1 | 1 | 1 | 1 |
| house_manual | 1 | 0 | 0 | 0 | 1 | 0 |
| visit_log | 1 | 0 | 1 | 1 | 1 | 1 |
| memory | 1 | 0 | 1 | 0 | 3 | 0 |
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
  `[relations kind="notes"]` section. So does Event, for the memories of it.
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

## The forms

Each control of a create or edit form is asked for once when the form opens: one call into the plugin VM for each. A to-do
has four of them, an event five, a shopping list four, other types none or one. Only "With" (to-do, event, trip) runs a query, the people, one
page of 100 at most. Typing and choosing ask the server nothing.

## The Memories page

On this day takes two queries (memories and photos of these days), and a third one when a photo
belongs to a memory of another day. On a day with nothing the third one finds the memory from the
album instead: one row for each memory and person, with name, day and people only. With fewer than 30 memories
a fourth one reads the photos that are in none. The Memories page needs these only when the days around today are empty as well.
Whose turn it is takes 0.07 seconds with 1,000 memories of three years.

The buttons of the years are only for years with something in them. That takes one grouped
query for each kind of entry, five in all, whatever is shown. Today and the Memories page ask
for photos without a day (`api/undated`, one query) after they are drawn, and read up to 20
files, four at a time and 128 KB of each. Each file is read once, not once a visit.

## Gift ideas under a birthday

Today and Upcoming run one more query when they show a birthday: the open gift ideas, 100 at most,
read once for the page and counted by person in Lua. The one whose birthday it is gets no such
query for their own row.

## Who belongs to whom

The ties between all people are read once for a page, one `list_group_relations` for each 100, with
at most 50 of them. Twelve people in two families of three generations have 34 rows, 60 people in ten
such families 178, because the host keeps each tie from both sides. What follows from them is worked
out in Lua: 0.002 seconds with 12 people, 0.03 with 60 and 0.1 with 120. Besides them the
People page reads the places and practices, one query for each 100 of them. Today, the People section
and Upcoming read the ties for the words beside a birthday, and for the question of the day.

The capture box reads them only for a line that has the form of such a sentence, or a word such as
"Mum" that nobody is known by yet.

## Reading with AI

A page asks the host once whether an AI is there; no provider is called for that. The check page and each change on it
look up what is in the hub around the entries: at most two queries for events and trips, a third for a shift without its times, two for to-dos, and one
for each other kind of entry in the letter. With 30 entries that is 0.2 seconds. Save does the same once more, in its transaction.

A recipe from a link is read by the hub's own VM, and everybody waits meanwhile: 0.5 seconds for a page of 2 MB, 2 for one
that was made to be slow. A page over 2 MB is not looked into, and all links of one request have 8 seconds together. Each new reading looks
through the readings that are kept, to delete those of more than a week ago.

## The capture box

The preview (`api/parse`) reads the people for every line. A short line without a day or a
person runs one query for a recipe of exactly that name, and one for the dinners of two weeks when
there is one. A line that calls something off runs one query for the events of that day.
