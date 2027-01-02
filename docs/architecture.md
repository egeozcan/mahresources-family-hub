# Architecture

`plugin.lua` is generated: `scripts/build.sh` concatenates `src/*.lua` in
filename order, wrapping each file in `do ... end` so file-level locals never
collide. All shared state lives in the global `FH` table. Top-level code must
be pure because the host runs the file at discovery and again at load; data
tables are reset with `= {}` on each load (the double-load test enforces it).
The host is gopher-lua (Lua 5.1 semantics: no require, load, dofile or os). Its patterns do not
know `%f`: they find nothing, and no error says so. The unit tests run on ordinary Lua and would not
notice, so `compat_test.lua` looks for it.

## Files

| File | Owner | Purpose |
| --- | --- | --- |
| 00-manifest | A | `plugin` table, `FH.NAME/VERSION/CURRENCY/TZ`, kv key names |
| 10-core | A | `FH.begin`, `FH.util`, `FH.json`, `FH.dates`, `FH.core` helpers |
| 11-taxonomy | A | `FH.carriers`, `FH.carrier[key]`, field constructors, relation types, tags |
| 12-schema | A | `FH.schema.build(spec)`, `FH.schema.section_config(spec)` |
| 13-rules | A | `FH.RULES`, `FH.rules.*` MRQL builders, `FH.SAVED_QUERIES` |
| 14-css | A | `FH.css.base/build/share` |
| 20-setup | A | `FH.setup` (run, reset, status, rules_report) |
| 30-templates | B | `FH.templates.for_carrier`, `FH.templates.register` |
| 15-css-hub | A | `FH.css.hub()`, the styles of the pages only; a page file adds its own with `FH.css.add` |
| 15-when | C | `FH.when`: days, times and rhythms in a typed line |
| 16-capture | C | `FH.capture.parse(text, opts)`: one typed line to kind, title, person, date, time, repeat |
| 17-letters | C | `FH.capture.message`: greetings, sign-offs and what to bring in a pasted message |
| 17-simpler | C | `FH.capture.simpler`: a line said the way the rest reads it ("swapped shifts, now late on Friday") |
| 18-apart | C | `FH.capture.apart`: several entries in one line. Also "the kids", shifts "until Sunday", birthdays, and what is to buy "for Saturday" |
| 18-plain | C | Wraps `FH.capture.parse` once more: short everyday lines that say nothing of what they are. "Fish fingers for dinner", where a key is, tips and ideas, a child's saying, who has a temperature. `read.dish` and `read.books` are the kinds it may be besides |
| 18-spoken | C | Wraps `FH.capture.parse`: whole sentences put as the shorter line that says the same ("we need to buy milk", "there is no bread"), two things on one day, medicine with its times, packed lunches, what was rather than what is to be done |
| 19-more-rounds | C | Wraps `FH.capture.parse`: "last done 1 October", two rhythms in one line, twice a day, "twice a year", "in term time" |
| 19-rounds | C | Wraps `FH.capture.parse` and `apart`: who takes a child in turns (`C.goes_in_turns`), blocks of days and weekends that come again, two weekdays with an hour each |
| 19-two-things | C | Wraps `FH.capture.parse` once more: a line about two people, an event with a job behind its comma (`read.split`), everybody who is picked up, a week or a month without a day (`read.vague`), days written out in words |
| 19-whereto | C | Wraps `FH.capture.parse` for short lines about somebody: where a child is ("Theo to Ben's"), who comes, wishes for Christmas, facts (allergy, phone number), two sentences joined by "and"; `C.in_cell` reads a cell of the week as the box reads the name in front |
| 19-who-when | C | Wraps `FH.capture.parse`, `apart` and `goes_in_turns`: "every school day" (`read.school_days`), "every Saturday in January", "Lena Mon Wed Fri, Theo Tue Thu", "Jonas then Mira", "snow day" |
| 19-whose | C | The last look at a line, outermost around `FH.capture.parse`: moments with a comma, whom the second half of a line is about, who goes on a visit, what is of the person who types ("yoga"), names that lost a word in the middle |
| 32-editors | B | `FH.editors`: the controls of the create and edit forms (`mah.meta_editor`), and what each gets from the server. What they do is in `public/family-hub-editors.js` |
| 34-so-far | C | `FH.so_far`: what an op has written so far, which the host's queries do not find before its transaction ends |
| 35-ui | C | `FH.ui`: the page frame, sections, buttons, panels, form fields, the capture box |
| 36-actions | C | `FH.actions`: the ops behind the buttons, each with its undo |
| 36-in-one-save | C | `FH.actions`: several changes of one save with one Undo (`A.join_undo`), and which part of a block of days has a day by now (`A.part_on`) |
| 37-asks | C | `FH.asks`: what the hub asks about a typed line, and the ops that answer |
| 38-add-to-it | C | `FH.actions`: what a letter says of an entry that is there. The op `entry_add` fills its empty fields and puts the rest under its description, `A.this_time` moves one round with details of its own |
| 38-from-now-on | C | Wraps `K.move`, `cancelled`, `preview` and `saved` of `FH.asks`: "… from now on", "no more … after", whose chore it is, who goes along, and what would begin in the school holidays |
| 39-same-days | C | Wraps `K.move`, `cancelled`, `untimed` and `bin_day` of `FH.asks`: an event of several days or a trip that is there already, the same to-do typed a second time (`K.there_already`), "delete …", "at 15:00 not 16:00" |
| 39-this-time | C | Wraps `K.move`, `cancelled` and `preview` of `FH.asks`: one time that changes ("bins on Friday this week", "Mira does the bins this week", "no swimming 29 Dec and 5 Jan", op `skip_days`), and "is now at 17:00" for all that are to come |
| 39-what-rhythm | C | Wraps `K.move`, `preview` and `saved` of `FH.asks`: another rhythm, weekdays or end for what is there already ("judo every two weeks from now on", "judo until end of June"), with the op `new_rhythm`; "Change it to …" where a line has the name of a series |
| 40-hub | C | `FH.hub`: the hub's queries, model, agenda and sections, the upcoming page |
| 41-kin | C | `FH.kin`: who belongs to whom, without the host: the kinds and their words, the graph (`N.graph`), what is worked out (`N.work_out`), lines and phrases, what cannot be (`N.refuse`), the Role that follows. And reading the ties (`N.fetch`) |
| 42-kin-ops | C | The ops `relate`, `unrelate`, `kin_back`, `kin_home` and `kin_skip`, and the writing of relations |
| 43-kin-questions | C | `N.questions`: what the hub asks about the people, on the page People and one a day on Today |
| 44-kin-lines | C | "Paul is Theo's friend": wraps `K.move` (`N.read`). Who "Mum" and "Oma" are (`N.answer`, `N.meant_by`) |
| 45-kin-page | C | The page People, the panel of a person, the ties in the header of a Person (shortcode `kin`) and beside a birthday (`N.outside`) |
| 47-allergens | C | `FH.week`: the allergies at home and the words, English and German, that name them |
| 48-dishes | C | `FH.week`: what the words of a dinner mean: recipes, sides, ready made, nothing to cook |
| 49-recipes | C | `FH.week`: reading and writing the ingredients of a recipe, one shopping line per ingredient |
| 50-week | C | `FH.week`: the Week page and dinners |
| 51-away | C | `FH.away`: what repeats is skipped while a trip or the holidays last |
| 51-give-days | C | The op `give_days`: every day of a daily chore from one day to another is somebody else's, or somebody else goes along to these rounds of an event. `K.along`: "gym on 9 January with Mira". `K.fetched`: "Jonas picks up Theo on Tuesday" |
| 51-no-school | C | `FH.away`: single days without school, what is for school, and what is off then by itself |
| 51-amounts | C | `FH.amounts`: reading, comparing and adding amounts ("2 on the list, 6 more, 8 in total") |
| 51-said | C | `FH.week`: sentences about dinners: none, eating out, "instead of", swaps, "for 8", `recipe ...`, `ingredients for ...`, "what is for dinner", and "Make it the dinner" for what became something else |
| 51-block-days | C | The op `block_day`: one day of several that come again and again is taken out or changed; that week leaves the series as entries of its own (`round_of`). The op `block_list` does so with a whole week of shifts and opens its list of what is skipped or given away. Wraps the op `move`, `A.skip_item`, `K.one_of_days`, `FH.away.week_html` and `FH.away.offer` |
| 51-bare | C | `FH.week`: dinners without a recipe or with an empty one, a line each, and recipes for more than are at home |
| 51-cooks | C | `FH.week`: who cooks a dinner, and the ingredients of a recipe put on the list without a day |
| 51-missed | C | Wraps `FH.capture.parse`: what is packed for something is let go when it was missed (`let_go`) |
| 51-rounds | C | `FH.week`: a dinner that comes back every week: said, stopped, gone on with |
| 51-turns-on-days | C | `A.turn_days`: whose which weekday is, when several days are taken in turns. Wraps `FH.capture.parse` ("take Theo to judo in turns") and `K.preview` ("A week each instead"). Wraps the op `move`: another weekday, or one less, deals the turns out again over all entries of the chore, and somebody who is in the turns already and gets it "from now on" ends them. `shares` on a to-do ("Lena, Theo") says that its weekdays are one chore, also when each of them has a day of their own (`FH.rules.whose`) |
| 51-turns-by-week | C | Wraps `FH.capture.parse` and `K.move`: "one week Lena, one week Theo" (`turns_by`), also for a chore that is there already |
| 51-who-does | C | Wraps `FH.capture.parse`, `K.move`, `K.cancelled`, `K.preview` and `K.saved`: a chore that is there already and is said again with whose it is, a few other words for a change, and bin day in the words of any chore (`no_bins`) |
| 51-written-otherwise | C | Wraps `FH.capture.parse`, `K.preview`, `K.saved`, `K.move` and `K.cancelled`: "until Easter", "until the summer holidays" (`read.until_words`), "rent every 1st and 15th", "bins this week on Saturday", "no more guitar", "swap the bathroom Lena and Theo" (op `swap_turns`), "judo now 17:30", "no chores next week" (op `skip_all`). Wraps `K.done`: "bathroom done". `K.beside` asks about a single thing that has the name of something that comes back |
| 51-you-have-that | C | A line about a series that is there changes it, with "Make a new entry" beside it. Wraps `K.move` ("judo at 18:00 on Tuesday", "is at 18:00 next week", "also on Thursdays", "goes on until June", "not in the school holidays", "school run: Jonas and Mira take turns", "Jonas does the school run next week", "Jonas can't do the bathroom on Saturday", "Lena is better"), `K.cancelled` ("no judo for two weeks", "delete judo"), `C.parse` and the ops `away` (which then offers `term_only`), `move`, `each_day` and `delete` (which offer the bag of a lesson as well). The op `for_each` does several changes at once, one write for each row |
| 51-your-weekdays | C | Loaded last of these. The ops `only_days` (what comes every day becomes one entry for each day that stays; `who` gives one weekday to somebody for good) and `begin_again` (a series that has ended starts anew as a copy). Wraps `K.move` ("only on weekends", "except Sundays", "does it every Monday", "is paused", "starts again on 5 March"), `K.cancelled` ("for the next 3 weeks"), `FH.capture.parse` ("Lena waters the cactus") and the op `move` (the seven boxes of the panel, `week_days`). `K.in_plain_words` puts a change into the words that are read ("skip the hoover on Fridays" is "no hoover on Fridays", "half an hour later" a time). `K.not_understood` asks what changes when a line names a series that is there and nothing else has read it |
| 51-your-weeks | C | Odd and even weeks (`FH.dates.week_number`), the op `each_turn` (turns dealt out by the day, offered when one of several weekdays was given turns), "stop judo now", "starts again on" for what is still on. One time at another place or under another name (`env.once_there`), a change "from now on" that can go back for 60 days (`changed:series`, op `back_to_before`), an illness that lasts longer, "by week", "every morning and every evening" as two. Wraps `C.parse`, `K.move`, `K.preview`, `K.in_plain_words` and the op `move` |
| 51-words-again | C | Wraps `K.move` and `FH.capture.parse`: `K.goes_on` ("resume climbing"), "is Lena's job this week", "Helga can't pick up Theo". Wraps `K.preview`: one of two weekdays is there already. `K.on_calendar` puts the dates of holidays of the calendar in place of their name, before a line is read |
| 52-shopping | C | `FH.shopping`: the Shopping page, the hub section, ingredients |
| 53-shelves | C | `FH.shelves`: where a thing probably stands in the shop, by its word |
| 54-memories | C | `FH.memories`: the Memories page, On this day |
| 55-memories-save | C | saving, changing and deleting memories and photos |
| 56-memories-library | C | photos that came into the library another way: their days, and into the album |
| 60-read | C | `FH.read`: what an AI has read, before anybody has looked at it: the kinds and their fields, the form of an answer (`R.schema`), what the AI is told (`R.instructions`), how its text is tamed (`R.tame`) and checked (`R.check`) |
| 61-read-match, 61-read-notices, 61-read-course, 61-read-weekdays, 61-read-called, 61-read-one-each, 61-read-files | C | What of a letter is in the hub already (`R.known`, `R.match`), what is said and asked about each entry (`R.view`), a course that is there as single dates (`P.look_at_course`), a letter that is about some weekdays of what comes on several (`P.look_at_weekdays`), a series or a course that has another name in the letter (`P.ask_called`), what is closed (`P.closed_name`, `P.look_at_closed`), that two of them do not go into one (`R.one_each`), and which file goes with which entry. No writes, no HTML |
| 61-read-tasks | C | The four tasks for the host's agent, and `FH.readings`: what is kept of an answer |
| 62-read-page | C | The page `read`: the start, the check page, what was saved, and the ways to it from the box, the inbox and Shopping |
| 63-read-entries, 63-read-weekdays, 63-read-papers, 63-read-save, 63-read-undo | C | The ops `read_save` and `read_undo`, what comes "every weekday" and becomes one entry for each of them (`S.divide`), and `file_paper` for a file that is the entry itself |
| 64-recipe-page | C | `FH.recipe_page`: a recipe out of a web page (`application/ld+json`), without an AI, or the page's plain text |
| 64-recipe-form | C | `FH.week`: the form of a recipe filled in from its page, a photo, a PDF, a name or a pasted text: the ways in, what was read, "What is on the photo?" on the page of a recipe |
| 65-from-recipes | C | `FH.from_recipes`: "From recipes" on Shopping, the op `recipes_need` (which ones, for how many) and `recipes_shop` (one list of what they need, onto the shopping list). `google_html` and the op `recipes_tasks`, for Google Tasks |
| 66-ideas | C | `FH.week`: "Ask an AI for ideas" on the Week page, and the op `ideas_plan` |
| 90-init | A | `init()`, the API endpoints |

## Contracts for lanes B and C

### Carrier spec (`FH.carriers`, ordered; `FH.carrier[key]`)

Fields: `key`, `kind` (`group`, `note`, `resource`), `name`, `plural`, `emoji`,
`family` (`people|household|admin|plans`), `description`, `fields`, `hub`,
`shareable`, `section_config`, `form`. Field fields: `key`, `label`, `type`, `format`,
`options`, `fields`, `card`, `key_fact`, `sensitive`, `description`, `min`,
`max`, `max_length`, `money`, and for the form `half`, `form_group`, `by_hub`,
`internal`, `editor`. Helpers: `FH.carrier_card_fields(spec)`,
`FH.carrier_key_facts(spec)`, `FH.carrier_field(spec, key)`.

Keys: groups person, residence, vehicle, contract, institution, trip, event,
project; notes todo, week_plan, recipe, checklist, shopping_list, itinerary, house_manual,
visit_log, memory, gift_idea; resources id_document, receipt,
contract_document, medical_record, manual, keepsake, photo. Shareable notes:
recipe, checklist, itinerary, house_manual, memory.

### The forms

The create and edit forms are the host's. The hub only says how they stand, in three places that setup writes:

- `section_config.form` (`FH.schema.section_config`, from `form` of the carrier): what the form's own fields are
  called and whether they are shown, under "More fields" or off. Called "owner" in the data, "Who does it" in the form.
- The schema (`FH.schema.build`): `x-form` with the folding parts, `readOnly` for what the hub writes (`by_hub`),
  `x-form.hidden` for what means nothing to a reader (`internal`), and `x-editor`. The form shows fields in the order of
  `fields`, so the order there is that of the form, and the fields of one part stand together. `additionalProperties`
  stays unset: keys without a field (`skipped`, `school_days`, `shares`, `given`) have to live through a save.
- `custom_form_guide` (`T.GUIDES`).

A field that the hub starts to write needs `by_hub` or `internal`; `tests/lua/form_test.lua` fails for one whose
description says that the hub fills it in and that has neither. A control (`FH.editors.LIST`) stores what a plain field
stored, hands nothing back until somebody changes something, and keeps what it cannot read. In a description,
"(Written 09:00.)" at the end is for a plain text field: a control leaves it out.

### kv keys

- `cfg_taxonomy`: `{version, plugin_version (FH.VERSION, stamped only by a setup run whose carriers all succeeded; status.outdated when it differs), groups{key=id}, notes{key=id}, resources{key=id},
  tags{important,to_file,tax}, relation_types{key=id, including back_key},
  saved_queries{key=id}, default_resource_category, setup_at}`. Read it with
  `FH.core.taxonomy()` and look a carrier up with `FH.core.carrier_id(tax, key)`.
- `ledger`: `{["category:ID"]={field=sha256}}`, also `note_type:ID`,
  `resource_category:ID`, `saved_query:ID`. A managed field is overwritten only
  when empty, when its hash equals the ledger hash, or when forced by reset.

- `away:kept`: `{[id] = {name, meta}}`, the days and the `skipped` of each trip that is not over
  (`Y.remember`), for when it is deleted on the host's page.
- `changed:series`: up to 30 series that were changed "from now on" in the last 60 days, the latest change of each, `{id, key, date, text, undo}`
- `removed:series`: the last five series that were removed or stopped today or yesterday, `{key, date, text, undo, stopped}`
  (`A.removed`). `bring_back` runs that undo. The `recreate` in it has the key as `removed`, so that
  neither the line nor the message can bring it back twice.
- `print:<year>:out:<key>` and `print:<year>:in:<key>`: what was left out of the printed year
  or put into it by hand; the key is `12` for the photo 12 and `m7` for the memory 7. One entry
  for each choice, so two people who choose at once overwrite nothing of each other
  (`M.print_choices`, `M.choose_print`). The print of one person has its own, with
  the person after the year: `print:<year>:p<person>:out:<key>`. It starts with none.

- `kin_asked`: `{[key] = true}`, the questions about people that were answered with "No" or "Don't ask": `home:<id>`, `who:<id>`,
  `parents:<id>`, `alone:<id>`, `calls:<id>:<id>`, `couple:<id>-<id>` (`N.asked`, op `kin_skip`).
- `kin_today:<user id>`: the day from which Today may ask this account such a question again. The next day after an
  answer, a week after "Not now".

- `reading:<account>:<id>`: what an AI has read, for a week after it was last changed; its shape is in `src/61-read-tasks.lua`.
  `reading-photo:<account>:<id>:<n>`: a small copy of its photo `n` in base64, to compare with on another device. Both go when a
  later reading of anybody is made and they are too old. Nobody but that account gets them from the hub.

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

### The agenda

`FH.hub.agenda(today, data, from, to, {as_dated})` turns the hub's query results
into one item per day of everything dated: rounds of repeating events and
to-dos, each day of an event or trip that spans several, birthdays, bin day.
Today, Week and the month grid all draw from it. A late to-do stands on today;
with `as_dated` (the month grid) it stays on its own day. `H.queries` is 26
queries. Events beyond the first 100 are read a page at a time, up to
`H.PAGES_MAX` pages, so only a large library costs more. Shopping and On this day
add their own.

`H.by_person` puts an item under its owner and under everybody `with` names;
`H.for_person` narrows to one person plus what is nobody's in particular
(`H.concerns`).

### Repeats

`D.next_repeat` counts from the first date, so the 31st never drifts. `month_weekday` reads from that date
which weekday of the month it is; `month_last` is the last one. `skips`
lists rounds that do not take place and `repeats_until` ends an event or a to-do. A to-do
is one note that moves on when it is ticked, so it stores more:

| Field | Meaning |
| --- | --- |
| `repeat_from` | The date the rounds are counted from |
| `moved` | "from > to": this round only is on another day |
| `usually` | Who has it when somebody else took this round |
| `with` | Who does it as well; "in turns with Lena" swaps with the owner at each tick (`FH.rules.turn`; `first_on` in `move` and `bins` is the round the first name is meant for, and `A.first_on` counts back from it; `FH.rules.turns_between` counts skipped rounds too, so a round left out changes nobody else's), and "all of us" means nobody in particular has to be found |
| `with` of an event | "in turns with Mira, Jonas" names all who take turns, the first for its first date: its owner is the child. `FH.rules.goes_along` counts the rounds since then (`rounds_since`), skipped ones too, and gives who has a round; `H.with_of` puts that person into `item.with` and the list as it goes on into `item.turns`. `split_series` turns the list along when a series gets a new first date |
| `goes_alone` | `true` on an event of a child: nobody needs to take them, so "who takes Theo?" is not asked |
| `called_off` | The `skips` that were skipped and not moved; the Week page shows them (`H.called_off`), also for events |

What comes every day (`FH.rules.EVERY_DAY`: daily and weekdays) lapses at midnight. `due` in the note stays the
day the last tick has set, and `FH.rules.as_of(row, today, people)` works out on reading what holds today: the
first round from today on, whoever's turn that is, and `lapsed.missed` for "not ticked yesterday"; after `repeats_until` it is
over. `H.lapse` does it for the to-dos of a page (`H.agenda` and `H.model` begin with it), `A.entry` for
the ops, and the first write of an op (`A.set_meta`) writes the day and the owner with it. No page view writes.
`done` takes an older `due` for today's round, and with `on` writes down the round of that day (`done_before`); so it does
with `days_ago`, of a tick that the browser could not send at the time.

A weekly chore on two weekdays is two notes. `FH.rules.one_of_days(rows, today)` (in `H.lapse` and `A.entry`) puts the
older of them (of one name, hour and `FH.rules.whose`: with turns, all who take them) on its next day once another of them has come or was ticked, so that one row asks for it. What is changed for one time
is a note of its own (`round_of`), and `over_after` ends it when the series comes again.

Two more lapse in the same way. With `let_go` (`FH.rules.passes`) a round is over a day after it was due, for a bag that is packed
for something; where nobody has said it, the name decides (`FH.capture.no_use_later`). `over_after` is the last day of the trip for
which somebody has a job "Meanwhile": after it the entry reads as done.

A chore typed without a day of its own ("every 6 weeks") has `from_done`: ticked well off its plan (`A.well_off`), the next round is
counted from today instead of from the day it was due. A day given to it later takes that away.

`turns_by` "week" lets a chore that comes several times a week change hands on Mondays: `FH.rules.turns_between` counts weeks
then and not rounds, and everything that asks whose a round is goes through it. On an event it is about who goes along,
and `FH.rules.rounds_since` counts the weeks.

A chore ticked late leaves out a round that is close by: `A.next_due` returns that round as
`near`, for rhythms of 14 days and more, and the message offers "Keep Wed 23 Dec" (op
`keep_near`). `put_back` takes a date out of `skips` and `called_off` again. `usual` deletes the copy of one round (`round_of`) and puts that date back as well; of somebody who stands in for several days (a copy with `repeats` and `repeats_until`) it puts back all rounds still ahead, and a copy with ticked rounds ends instead of being deleted; `not_yet` writes nothing and says why a later round cannot be ticked.

`skip_until` leaves out the rounds of an event or a to-do from `from` (or today) to the day before
`date`: `pause_part` does it for each part of a series and for its stand-ins (`round_of`), `also` are its
other weekdays. `K.pauses` in `src/37-asks.lua` reads it from a line, the menu has it as "Pause until …".
Nothing of its own is stored for a pause: `K.pause_at` finds it again in `called_off`, as several rounds in a row with none
between them that takes place (a round that was put on another day does, there), and `end_pause` puts back what is left of it, from today or from `from` on. `H.paused` says it of the round an entry goes on with. With `stop` a button of the menu sends the day and the other weekdays, and the rule `bin_day <date>` makes the bins a chore first. `stop_series` is what "stop football" does (`stops`): the
`repeats_until` of the menu, for all of its weekdays. `remove_days` removes the entries of several weekdays as one line of "Removed".

A line may leave days out ("but not on 28 December"): `without_days` in `src/19-rounds.lua` puts them into `read.left_out`, and
`C.leave_out` turns those that hit a round into `skips`, once the day and the rhythm are known. A series whose first round is left out begins with the next.
What is on several weekdays is an entry for each: `each_day` in `src/38-from-now-on.lua` runs a `move` for every one, with one Undo.
`on_days` there sets the weekdays of it ("only on Tuesdays"): it moves, adds and ends entries in one step.
`move_op` in `src/37-asks.lua` chooses the round that "moved to Friday" is about, and `or_on` is the other Friday.
`A.move_too` offers to move what is packed for an event that moved, for good or once.
`K.without_holidays` in `src/38-from-now-on.lua` applies the two holiday buttons, which send the line again with `starts` or `no_school` (op `instead`; `also` are the entries of the other weekdays).

`one_day` skips or gives away one day of what comes every day. The page (`pickDay`) writes the day chosen there into the
other forms and buttons of the panel, too. `W.said_once` says what stands above the week and not on each day.

`turn_into` writes an event again as a to-do, or the other way round, and deletes the first.

`src/51-no-school.lua` keeps what is `school_days` (in the meta of a to-do or event that repeats in any rhythm; `Y.set_term` sets it on one that is there) off on the days
without school. `Y.leave_out` does it when it is added (`Y.free_days` are the holidays and single days of the next 400 days), and
`Y.no_school` when such a day is added or moved; both write the rounds into `skipped` of the holidays, so `Y.settle` brings them
back. `Y.no_school_on` knows the words, `Y.frees` whose days they are, and `Y.for_school` what is ticked in the list.
Holidays and lessons of one letter know of each other in either order, as `Y.free_days` and `Y.repeating` read what was written so far.

`away` (`src/51-away.lua`) skips the rounds of several entries for the days of a trip, or of an event
of several days (`carrier = "event"`; `Y.sort_of` tells from its name whether it is "school", "away", "ill" or the break of "one" thing, and
`Y.absence` whether that goes for an event of a single day as well; for "one" only the series it names is ticked (`Y.is_of`), and `?skip=<id>` on the Week page shows the list of any). Each row is
written once: `skips` and `called_off` get all of its rounds, and a to-do that is due in those days
moves on to its first round after them, by `next_round`. Of "every 3 days" the days between are left
out too, because its count shifts with the day it is done. The trip keeps in `goes_on` what was
unticked, in `as_usual` what whoever is away does all the same, and in `skipped` which rounds it left out ("group:7 2026-12-30 2027-01-06; note>5
2026-12-28"; ">" is what somebody else has meanwhile, a copy with `round_of` (`Y.give`; with a rhythm
and an end for more than one round), while the series skips these days without calling them off).
When only some of them are away, `Y.list` has only their rounds (`who_has` counts the turns), and
`concerned` ticks nothing but their own events. `Y.travels` leaves out who does not come along. A row that somebody can take has `ask` ("job" or
"child"), `takers` and `preset`. Bin days that are no chore are rows of the kind "bins", which `away`
makes a chore first, to be skipped or given away. `Y.takers` gives who is not away on a day, for "whose job?" and the panels.
A trip is deleted on the host's page, which tells the hub nothing: `Y.remember` keeps a copy of its
days and its `skipped` in kv with every change (`A.set_meta`), and when the trip is gone the Week page
offers `away_gone`. `Y.settle` puts back what
lies on none of its days any more: for `delete`, `move` and `cut_day`, and as `away_back` where the
days were changed on the host's page (`stale` finds that on the Week page, without a query). A round
that is no longer in `called_off` was put back by hand; one that another trip covers stays off and
goes over into the `skipped` of that one. When everybody at home travels, the dinners of those days are rows as well
(`kind = "dinner"`, by dish), which `W.set_days` clears. `Y.no_dinner` gives the days on which nobody
eats at home, all but the last of each trip and of each event called away, and `one_week` leaves
their dinners out unless `goes_on` names them. Today and the Week page have read the trips and events
already (`H.leave_away`); Shopping and the ops need one query for it. `put_back` takes `date` or `dates`; a to-do that has moved on is due on that day again.

An entry that stands in for one round has `round_of` (the series), `round` (the day it
replaces) and `usual` ("Wed 17:00", for the row). `from_now_on` makes it the rule: the
series goes on from that round like the stand-in, which is deleted. When a series changes for good, `follow` takes
the stand-ins along that are not before the first changed round (`only`); a new place reaches those that were in the old one.

One changed round of an event, or a later round of a to-do, becomes an entry of
its own and the series skips that date. A new rhythm (op `move`) starts the count at
the round the person looked at when the old first date would leave that one out.

`given` on a to-do that repeats ("2027-04-11 > 2027-04-13") keeps which of its rounds are entries of
their own, and on which day: once that day has come, an earlier round that was not ticked is over
(`FH.rules.turned_over`), as if the round had been the chore's own.

`bins_of` on a to-do names the residence whose bins it is about. While such a to-do is
open, `H.agenda` leaves out that residence's bin days. Bin days before today are left out too:
nothing says whether the bins went out. Their menu is the one of a chore under the rule
`bin_day <date>`: `move` and `skip` make the chores first (`A.op "bins"` with `change`).

`H.late` lists what is overdue and no to-do for the Week page; `H.wants_attention` is the
test it shares with Needs attention.

### Pages and ops

Every function that is given to the host, a page, an endpoint, a shortcode or a task, calls `FH.begin()` first. When a request is
cut off, because the phone went off or it took too long, the host stops the plugin's code wherever it is. The transaction is
rolled back, but no line after it runs, so what a module keeps only while it works on a request is still there. It adds a function that
clears it to `FH.FORGETS`. `tests/lua/begin_test.lua` tries every function that `init()` registers.

A page registers with `FH.ui.page(ctx, {key, body, capture, after})`, which
checks the host and setup, then draws the frame, the page links and the capture
box. Everything a change can alter sits in `#fh-live`.

A button carries `data-fh-do="<op>"` and `data-fh-args='{...}'`; a form carries
`data-fh-form="<op>"` and the same `data-fh-args`. `public/family-hub.js` posts
them to `POST api/do`, shows the answer's `message` with its Undo, and fetches
the page again to swap `#fh-live`, keeping focus, open panels and typed text.

An op is a function in `FH.actions.ops`, `function(op, env) -> {message, undo}`.
It checks everything it is sent, since the browser may send anything, and calls
`A.fail("...")` with a sentence for the reader. `undo` is itself an op.
The answer may carry `offer`: `{label, op}` for one next step, or `{choices = {{label, op}}}` for the answers
to a question in the message, or for several next steps. A refusal may carry one, too.
`A.entry(kind, id, carrier, tax)` reads a row and refuses one of another carrier;
`A.set_meta(kind, row, changes)` writes one and returns the op that restores it.
A restore refuses when somebody changed the entry in between, its description (`description`, `description_now`) included.

The host answers a query from before the transaction an op runs in. So `A.write`, `A.erase`, `A.set_meta` and `A.create_note`
or `A.create_group` note what they write (`src/34-so-far.lua`), and `A.entry`, `A.look_up`, `FH.hub.fetch` (with `fits`) and what
is built on them hand out the rows as they are by now: changed, made, or left out when deleted. An op never calls
`mah.db.patch_*` or `delete_*` for an entry itself. The notes last as long as the transaction, and one that is taken back inside
of another takes its own along. Rows that are kept in `env` are those of the query, and go through `A.by_now` at each use.
An entry that is changed twice in one save has one undo, back to how it was before the first: `A.join_undo(ops, undo)`.

Every op runs in one transaction. A change sent with a `once` ticket is applied
once: the last `A.ANSWERS_KEPT` answers are kept in kv, so the page can send a
line again when the answer got lost, and the tickets of the last `A.TICKETS_KEPT`.
Ticks, list lines and capture lines go through one queue in the script. An op `dinners` is posted
at once and joins the queue when its line is lost (`waits`), with its fields marked. Each waits in
localStorage as `family-hub-op:<user id>:<ticket>` until it is answered, and the next hub
page of that account sends what is left, in order, with the same ticket. A refusal is told
once and the change dropped; a sign-in page or a 502 is no answer. `capture` takes
`days_ago`, so that "tomorrow" is counted from the day the line was written. `capture` sends `touched`, the fields the
person set by hand; the rest is read from the line again on the server.
`move` takes `date`, `time`, `with` and `person_id`, plus `only` (which round)
and `span = "every"` (all of them). For an event of several days `day`
names the one meant: without `span` it leaves the block, whose rest stays in one or two
parts (`skip` only takes it out), and with it all days move.
For a repeating event `span = "every"` with `only` counts from that round (`split_series`): the entry goes on
from there, with its links, and a copy that ends the day before keeps the earlier rounds.
Both have the same `series` ("note 5", "group 12"), and a later change "from now on", a new name,
a new rhythm, an end or a removal goes through to the parts that come after (`A.later_parts`). When it moves to another day or gets another rhythm, `FH.away.carry` works out `skips` and `called_off` anew: what a trip or the holidays had skipped from their days (their `skipped` is written, too), what was skipped by hand as the round of the same week or month. `row.carried` says where each day went, for the stand-ins (`follow`); `shifts` in the args tells an earlier part to move its own end along. `also` in a `move` (weekdays, 0 for Sunday) puts a weekly entry on further weekdays, with what was changed in the same form: the hub
has no rhythm of several days, so that is an entry of its own. It also takes `name`, `repeats` and
`repeats_until`, which belong to the whole entry. Both parts share one undo.

`done` stores who ticked a to-do (`done_by`) and what it was before (`done_undo`, the
undo op as JSON). `undone` puts that back, from the message or days later from a list.
Of a to-do that repeats it also writes the round to the front of `rounds`: the day it was due,
the day it was done if that is another one, and whose it was (`FH.rules.rounds` reads it, 100 are
kept). The Week page draws them with `H.done_rounds`. The status pill of a repeating to-do is
replaced by a button that calls the same op (`H.done_once` in src/30-templates.lua), because
"done" as a status would end the series.

`H.spread` gives an event a row under everybody who goes and marks two of one person's
events that overlap (`item.clashes`). `env.agenda` holds those rows for the pickers, and
`H.clash_text` asks the same for a line that is not saved yet. A day between the first and the
last of a trip clashes with every event that has a time, for its travellers (`H.travellers`: its owner
and the names in `with`) or, without any, for everybody. The relation "travels on" does not count,
because a plugin cannot read relations. `time_to` is when an event ends.

`env.me` is the person behind the account (`A.me`): the answer kept in kv under
`me:<user id>`, or else the person whose first name is the user name.

A memory or photo about several people is owned by the first of them and has the others
among its groups; `M.people_of` reads them and the filters ask `owner = N OR groups = N`.
The dinners add two queries (plans and recipes) and one read of the recipes' text.
On this day adds two queries, and a third one when a photo of the day belongs to a memory of
another day. A photo of a memory stands in the album and on paper with that memory,
whatever day it is from, and one of another year in its own year as well, with a link to the memory
(`M.with_photos`, `entry.memory`); here it brings the memory back, which says "photo from".
In the album and the print of one person a memory with words counts by its own people, or about nobody.
A photo of hers in a memory about others stands by itself and leads to it (`entry.theirs`).
"Find in the album" (`M.find_arg`, `M.finds`) goes into the queries of the streams as patterns of the
host, with its signs taken as they stand. A photo's name can be that of its file, so `M.found` looks at the
words under it once more. The months under a year come from the page when it has all of the year, and
else from the queries for the years (`years_of`).
The first and the last day of a holiday are worked out when it is shown (`M.stretch`): from the day
of the memory, when a photo has it, over photos no more than `M.SAME_TIME` days from the next one.
A memory whose day was set by hand or named by its words has `own_day` in its meta and shows that day
alone. For a memory that a photo brings back, one more query reads all its photos for this.
With nothing on the day, `M.look_back` shows one entry that is at least `M.OLD_ENOUGH` days old
(`M.from_the_album`: the third query, a fourth for loose photos in an album with fewer than `M.FEW` memories, and one
read for its story). Which one is a function of the album and the date alone, so nothing is stored and it is the same all day
and for everybody: `M.turn` goes through all days since the first entry came (`created`, or when it was old enough) and gives
each day the one that was not seen for the longest time, with the rests of `M.REST`. An entry that is added stands at the end of
the queue, so it changes nothing about today. The Memories page (`whole`) has all of the seven days around today instead,
below the day itself. On the hub it is no section
of its own: `H.today_html` puts `M.hub_section` at the end of today's column.

The host deletes no file inside of a transaction. An op that wants files gone returns
their ids as `drop` (or puts them into the refusal), and `A.run` deletes them after it.

Adding a person in a panel keeps the owner first (`first_stays`). The header of a memory names
them all with the shortcode `who`: a plugin shortcode does not run on a public share page, so
the names stay in. `album` links a person to the album.

The printed year picks its photos from all of the month (`M.for_paper`), whatever was chosen by
hand, and applies the choices after that: leaving one out never brings in another. The op `print`
stores a choice only where it differs from the hub's own, and its undo is refused when somebody
has chosen since.
On paper its columns are balanced; filling them one after the other made Chromium add an empty
sheet. A year with one entry has one column (`fh-book__year--one`). The host's previews end at 600
pixels, so the browser makes a copy of `PAPER_PIXELS` from each photo itself (`sharpen`), three at
a time: when the page is open on a wide screen, up to `PAPER_AHEAD` bytes, and all of them before
the Print button prints. It stops waiting when nothing has come for `PRINT_WAIT`.

`memory_edit` moves the photos of the old day along with the memory and keeps the days they had
in its undo. It gets what the form was opened with (`was_text`, `was_date`, `was_person_ids`, sent by
a form with `data-fh-guard`): people are changed one by one, and words or a day that somebody has
changed since are refused with the offers of `not_over_newer`. The browser carries these out itself
(`takeNewer`).

A memory keeps the ids of the files that were uploaded for it in its meta, `own_photos`. Only these
are offered for deletion when it is removed or they are taken out, and only when nothing else uses
them. Such an offer carries its question (`ask`), which the browser puts before it sends the op
(`askFirst`).

A video is no entry of the album. The form keeps one that was chosen (`films`), and the button in
the message uploads it as a plain file of the library. `videos_add` links it to the memory that was
just saved, or its id goes along as `videos` with the one that is saved next. `M.attach` puts it
after the pictures of its memory. The pictures go by the day and time they were taken (`M.row_time`; only
the day is stored, so the time comes from a phone's file name, and the browser uploads the photos of one
save in that order); those without a day come last, and one of another time does not lead.

A memory of an event has that event among its groups, beside its people; there is no relation of its
own for it. `M.event_of` finds it when the memory is written, with one query for the events of that
day: half the telling words of its title are in the line, or the one that says what it is
(`C.is_event`). An event that has people and none of the memory's is another story, and what somebody
only says (`C.told_part`, or in quotes) names no event. `api/parse` returns the event as `event` and
`event_id`; both forms send the id back as `no_event` when she says that it is not meant, and
`memory_event` takes the link off a card. "Make it a memory" on an event opens the form with it
(`M.form_event`, `?event=<id>&day=<date>`), which sends `event_id` and has a draft of its own.
`M.people_of` says which entries stand with a group that is no person, and only then
`M.events_of` takes one more query for the links. The memories of an event
that is deleted stay, and `recreate` links them again (`M.stand_with`).

A photo's stored width and height are those of the file, and a phone photo may be turned: a
single photo gets its shape from the picture itself. On paper `M.rows` puts pictures into rows by
these numbers, each with its shape in `--r`, and the script corrects that from the picture
(`trueShape`), so that those of a row are equally high.

The day of a memory nobody set by hand is decided in one place, `M.day_for`. The browser
reads the days out of the files and sends them as `photo_days`, to `api/parse` for what the
form shows and to the op for what is saved, which uses these alone, so that the day shown is the
day saved. When no file has a day, the browser asks `api/known` whether the album has the same
file, and shows the day it has there. Over plain http it cannot tell, and the day shown stays.
A month, a season, a feast or a year in the words (`FH.when.around`) gives a day of that time,
"around", unless a photo is from it.
Photos of the ordinary upload form have no day. Today and the Memories page ask `api/undated`
for up to `M.DAYS_READ` of them once they are drawn, read the first 128 KB of each file, and
send the days in one op, `photo_days`, when nothing else is going on. A photo whose file says
nothing gets `day_unknown` in its meta and is not read again; so does one whose move was undone.
Neither the op nor its undo touches a day somebody has set. A picture that is kept out of the
album has `album = "no"` in its meta and is not offered again (`album_add`, `album_back`).
A day the words name outright comes with a slack (`C.past_day`), and wins over photos that are
further from it than that. `C.without_day` takes that day off the start or end of the text,
unless the day was set by hand. `C.saying_from` finds where what somebody says begins; a day
after that is part of the saying.
`C.parse` marks a to-do that nothing in the line speaks for as `unsure`; the answer of
`capture` then offers the op `to_memory`. A memory it told from the wording alone is a `guess`,
and offers `to_todo`; when `C.is_sure` finds little doubt in it, `sure`, the box does not ask. A gift idea told from the wording is `wished` and offers a to-do, a to-do
that may be a present is `may_be_gift`. `api/parse` returns the same as `other`, which the box marks
in the row of kinds; the reading begins with "Not sure:" then, but for facts and outright wishes.
`near` names a kind that a phone has to show as well.

`api/parse` also returns one question at most as `ask`: `{text, choices: [{label, op | set,
clears}]}`. `set` fills fields of the box as if chosen by hand, `op` runs an op, `clears` empties the
box. `FH.asks.preview` decides which one, in this order: who "Mum" is (op `call_name`), which entry moves, whether "sat" is the day (`sure`), the field a fact
fits into (a person's, or the expiry date of an ID document), what is done already and can be ticked
off (`ticks`), whether it is an entry of the same day and time (`K.double`), an event to skip or delete, one entry or two (`both`), every
weekday, which evening, the week on screen (`week`, its Monday, sent by the Week page).
`FH.asks.saved` asks the same in the message. The op `instead` takes the entry back that was just
made and runs another op (`INSTEAD` names them) in its place, with one undo for both.
Queries still find that entry until the transaction is through, so `env.gone` holds its id.

What a family calls its own ("mum", "dad", "granny": `C.FAMILY`) is kept in kv for the person who
said it, `calls:<person id>`. `K.own_names` puts these into `called` of the people of a request, and
takes "mum" and "dad" from the pages out of it, where the hub knows who is speaking; "granny" on a page
holds for whoever has no own answer. `C.not_ours` finds the words that stand behind somebody else's
name ("mia's mum") and turns them off for that line.

`K.bin_day` offers to change the bin day of the only home (`bin_day <date>` for the op `move`), or the
chore it has become, in place of a second to-do for the bins.

A line with "can't" is an event, with what cannot be done in `read.cannot`; `K.saved` asks who does it
then, and the answer is a `capture` with everything set by hand. `K.cancelled` makes a `move` of "X
cancelled" when it is clear which one, with `skip` or `delete` as its op.

`FH.asks.move` reads "X moved to <when>" before `C.parse` does and looks for X among the events,
then the to-dos, of the next 120 days (`K.find`, which "X cancelled" uses, too). One that fits is
the kind `move`, with the arguments for the op `move` in `read.op`; several, or one of another
person than the line names, are a question. The kind `note` (`C.fact`) is an ordinary note
without a note type, owned by the person; `A.stored_as` knows that. `read.place` names the field
it would fit into, and the op `to_person` writes that: allergies, two sizes, the blood type and
the phone number, nothing else.

The "Add" of a day on the Week page sends the day as `day`, and is read by the same code: `move` and
`cancelled` look at that day first, and a bare hour ("dentist 9") is read as if the weekday stood
before it (`on_the_day`). Its questions are drawn at the line by `drawAsk`, as in the box. "07:00 or
19:00?" comes from `C.other_half`; what is mostly in the evening is `C.EVENINGS` and `C.AFTER_WORK`.

`capture` and `api/parse` take several lines, separated by a line feed: what was pasted. `said_in`
in 36-actions drops the greeting and the sign-off and hangs what to bring on the entry before it; when
one entry is left, it is read like a typed line. Else `lines_of` reads each by itself, gathers what goes on one shopping list, since a list that was just
written cannot be read back, and `save_all` makes one undo of it (`A.LINES_MAX` lines at most). The
answer of `api/parse` has the kind `lines` then, which no other op knows, and `rows`, one for each line
with its places in the text: "Leave out" takes these lines out of the field. The box is an `<input>`,
which drops line feeds, so the script takes the lines from the paste event, shows them with " / "
between them and sends them as lines; the draft and the lines that wait for a connection keep them, too.

With a time and no day `C.parse` sets `no_day` when it took today, and `strange` when a word is
near the name of a day (`FH.when.like_day`): then the entry is a to-do without a date, and
`reading` reads the line once more as soon as a day is picked, so that the time is kept.
`C.whole` makes a week or a weekend of the days that a shift, a stay or an absence takes.
`bare_title` takes a name off the title that stands behind it as the person anyway, in the reading and
in what is saved.

A line with more than one entry carries the others in `read.more`, as lines of their own.
`capture` saves them in one transaction, the dinners first and together: those of one week stand
in one note.

Under a day (`day`) that day counts, unless the line names another: a rhythm with a weekday
begins on the first such day from there on. With `cell`, the row of a person, the entry is that
person's unless the line names somebody other than after "with".

The server does not know the time of day where the family is. The page sends it with the line
(`clock`, "2026-12-22 18:05"), so a weekly line typed on its own weekday begins next week when its time is
over. Without it, it begins today, and the preview says "starting Tue 22 Dec".

The capture box keeps a begun line in sessionStorage (`fh-capture-begun`) with the fields set by
hand and whether photos were chosen. These fields go when another line is typed over it. The kind a
line with photos was read as is kept apart (`was`), and counts only while the photos are missing.
A form with `data-fh-draft` (the recipe) keeps its text fields in localStorage until it is saved or
its `data-fh-discard` is pressed.
The memory form keeps its draft in localStorage. The chosen files of both are in IndexedDB
(`family-hub`, store `photos`, by user and field) until they are saved or taken out, for a day
at most and up to 150 MB; without them the draft says that its photos have to be chosen again.

`photos`, how many files are chosen, goes to `api/parse` and to `capture` with the line: it is then
a memory, with its days read backwards, unless `C.is_plan` finds a plan or a paper in it, and
an event or a to-do made of it offers `to_memory` as well. `M.keep_with`
puts the photos with a to-do or gift idea (linked to the note) or an event (owned by it), in
the default resource category, so that the album leaves them out. `M.put_with` gives files of any kind to an entry that is there
already, with `entry_unhold` as its undo. `entry_unsave` is the undo
of both. `M.photo_link` shows them in a row, a PDF as a link of its own, and reads them once for a page, with at most two
queries and one read for each photo of an open to-do. The inbox and the album's count of
unfiled pictures leave out what belongs to a note, an event or an institution (`M.loose`), and a photo of the
album is in the inbox neither (`H.unowned`): about nobody alone, it is about all of them.

`U.photos_input` is a file field with the list of what is chosen. The script keeps the files,
adds what is picked later and draws the list; a form that is reset forgets them.

`FH.capture.words_for` gives the script every word that means a person ("Oma", what is under
"Also called"), so that the memory form ticks the same people as a line on Today. "Me" and "I" beside a
name are the reader (`FH.capture.all_about`, and the same rule in the script).

The host's viewer shows `data-resource-name` and `data-owner-name` of the link that opened it.
The album writes day, words and people there, and some CSS shows them on a phone as well.

The browser names the photos it uploaded for a save as `fresh`; only those go again when
the save is undone, and only while no other note holds them.

Without JavaScript the pages still read, and every item links to its own page. With it, a
plain click or tap (not Enter) on a name opens the panel of its row (`H.name_link`, `data-fh-opens`), and the panel
has the link to the page.

### Who belongs to whom

The ties are group relations of the host, of the types `parent_of`, `partner_of`, `sibling_of`, `relative_of` and
`friend_of` between two people. What the type does not say stands in the name of the relation, a word for what the
`from` side is to the other: `mother`, `stepfather`, `godmother`, `babysitter`; several with a comma. An empty name on
`parent_of` is "parent". A person's page of the host shows them as any relation, and a tie made there is read here.

The host makes a mirror for every relation (`child_of` for `parent_of`, the same type for the others) and deletes both
together, so `42-kin-ops` compares couples, not rows: `N.joined`, `N.parted` and `N.settled` say what the rows should
be, `write` brings the host there. The undo `kin_back` keeps the rows of the couples it changed. It refuses when
one of them has changed since. The host cannot clear a name; such a relation is made anew.

Words of ours are those of `N.WORDS`. Anything else in a name, and the description, belongs to whoever wrote it:
`N.settled`, which moves a word that nobody asked to move, never deletes a relation that has either.

Three things hold everywhere:

- What is worked out is never written down.
- Nobody's sex is guessed, neither from a name nor from a birthday. It comes from the words of the ties and from "Also called".
- No tie gives somebody the Role parent, partner or child. Those three mean "lives here", and the Week, the turns and
  the allergies go by them. Only `kin_home` and a person's page set them. A tie may turn "other", or a Role that itself
  came from a tie, into "grandparent", "relative" or "friend" (`N.follow`).

`mah.db.list_group_relations` is optional: without it `N.can_read()` is false, and the page, the box, Today and
the Person header do as they did before. Relations need the role of an editor on the host (`N.can_edit`).

Inside a transaction `mah.db.mrql_query` does not see what the transaction has written, while
`list_group_relations` does. So `create` in `42-kin-ops` keeps the row it has made.

### Dinners and the shopping list

A week plan remembers what the list holds for it: `on_list` (put there), `on_list_bought`
`on_list_stays` (she declined to take it off) and `left_out` (at home that week), each a `;`-joined line of amounts read
with `FH.amounts`. A week counts as its own no more than its dinners need. One calculation
says what is missing, for the messages, the prompts on Today and Shopping, their buttons and the
checklist: `read_weeks` adds up what is open and what is ticked (`stock`), `week_among` takes off
what the other weeks need, and `supply` compares the rest with the need. What a week has put on the
list stays its own, also when an earlier one needs more now. A ticked thing counts for its
amount only. Without an amount it counts for one week, while an open line without one will do for
several. What was for dinners that are eaten is neither in the basket (`W.eaten`) nor noted
for a coming one when the basket is cleared late. An open line "onions" without an amount does not say
how many a dinner needs: the need counts as missing, and `S.add` puts the amount into that line.
`on_list_stays` keeps the bare line, for the undo. After every
change of a dinner `W.settle` hands what is over to the weeks that lack it
(`W.hand_on`), the week the dinner moved to first unless it is more than a week away, and the undo takes that back with the
plan. The dinner itself is stored as her words only. `W.read_dish` finds the recipes in them (the
longest name wins; several may stand side by side, between "and", "with", "+", "/", ",") and what is left
over is an ingredient, so moves, undo, Today and Shopping need nothing more for a second
recipe. The number in "Lentil soup for 8" is part of these words as well (`W.for_people`), and `W.needed` takes
the amounts of the recipe times 8 / `W.servings` (`Q.scaled` rounds up to what can be bought). `W.servings` is
`meta.servings`, or a line such as "Serves 4"; without either the amounts stay as written, and `W.unsized_text` says so.
`W.said` reads the sentences that change a day (op `dinner_off`, a swap, "instead of") for the box, and
`W.said_in_field` for the field of a day. `W.dinner_words` in it reads those that name a dish: "for dinner on Thursday: fish", "cook ...",
"move ... to Friday". Ops that only answer, `dinner_answer`, change nothing and have no undo. `W.or_eaten` adds "Make it the dinner" and
"Save as recipe" to the message of an entry. `ready_made` on the everyday list holds the dishes that are bought as they are
(op `dish_buy`, for one or several, in one write of the list): each is its own ingredient until a recipe with ingredients has that name.
A recipe without ingredients, be it a link or a photo, is asked about like a dish without a recipe (`W.bare_of`). `needs_nothing` beside it
holds those that ask for neither a recipe nor a thing to buy (op `dish_nothing`). `W.things` leaves out who comes along.
`W.recipe_parts` takes a recipe apart into the fields of the form that changes it (op `recipe_change`):
its link, for how many it is, the lines of the ingredients, and those under the heading of the steps. Only these lines are replaced, an
ingredient she did not touch keeps its Markdown, and what does not stand in one piece has no field. The
browser sends what she changed with what stood there (`was_`), and a newer text refuses it, as with the memories.
`recipe_add` and `recipe_change` take the same fields: `name`, `link`, `servings`, `prep_minutes`, `cook_minutes`, `meal`, `ingredients` and
`how`. `meal` is the course of the carrier, or "dinner" (the main one, which a new recipe goes without) or "other" (no dinner, and nobody said
which); the numbers are read as they are typed ("4-6 people", "1 h 20"). All of them stand in one undo, `facts` of `recipe_back`.
`recipes` on the plan names which recipes the words of its dinners mean, a line each ("12 Fried
rice"). A read of the plans asks for those ids along with the names, and `W.follow_names` puts the
new name into the words when one was renamed; the next change to the plan stores it. A hook cannot
do that, because the host's inline rename does not fire the hooks of a note.

`dinners_by` on the plan says who set each day. An op `dinners` may carry `was_<day>`, what
the page showed; where that is not what is stored, the message names who came between.
`W.dinner_pop` is the panel of a dinner. The Week page has it in the grid, and `W.dinner_html`
puts the same one behind the line on Today and Shopping, with a small view of that week
(`week_view`) from what `weeks_shown` has read for the page already.
Up to three missing ingredients are named (`W.NAMED`); of more the number leads to `#week-shop`.
What is counted is bought whole (`Q.whole`); recipes and the days gone by keep their halves.
The op `week_add` puts there what the days `from` to `to` of a week lack, or only its single `days`. Of several lines for one thing, one is labelled with the dinner (`Q.alike`). What stands there goes to the earliest dinners (`W.lacking`),
also when it does not reach the others.
Tinned, frozen and dried things have a key of their own (`set_key` in `src/49-recipes.lua`), tinned ones
only where the bare word can be a fresh thing (`FH.shelves.fresh`): "2 tins of chickpeas" are chickpeas.
What is typed on Shopping never changes an amount without asking: `S.add` returns the offers
(`sum` adds, `larger` keeps the larger one).
Dishes without a recipe are suggested from the plans of the last `W.LOOK_BACK` days
(`W.other_dishes`), which the page reads anyway for "had lately". `W.recall` finds the day that speaks
against an idea (`near`), in the week before the days to plan and the two weeks of the view, `W.by_turn`
puts those behind the others, and `W.ideas_for` takes the few for one day and leaves the rest for the fold.
The recipes are read for that only where somebody at home has an allergy.
"Pizza every Friday" is no rhythm that is stored, and so cannot differ from what is planned: `C.by_weeks` reads it with the words of the to-dos,
`W.rounds` makes the days of `W.ROUNDS` weeks of it, and `W.plan_rounds` writes the plans of all these weeks in
one op, from one read of them. The op `dinner_every` puts a recipe in its place after "Did you mean".
`W.series` (`src/51-rounds.lua`) reads the rhythm back from the plans up to `W.FAR` days ahead, in the
query the pages make anyway: the same dish on the same weekday in three or more of the coming weeks. It
gives "every Fri", the notice in the last `W.LAST_WEEKS` days (op `dinner_on`) and "Later Fridays too" (op
`dinner_later`, whose undo holds that of the first change as well). `W.stopping` reads "no more pizza Fridays".
A recipe that is a link has it as a line of its text, "From [example.org](https://...)" (`from_link`), so
that it can be changed, undone and shared like the rest. A dinner that is a link is not saved: the op
answers with the way to the form (`W.ask_name`), and `recipe_add` with `day` plans it.
`often` holds names without amounts, and `often_once` those of them that were bought a single
time, which "Bought before" shows last.
`shop_gather` leaves something that is on several lists on one.

The open items stand in the order of `shop_order`, the way learned from the ticks when a basket
of at least `S.LEARN_FROM` things and half of the list is cleared; "usual" there means that she
does not want one. Without a way and with more than `S.AISLES_FROM` things, open and ticked, there is a list per shelf,
each under its heading (`h3.fh-aisle`). A thing
that is not on it gets a place between the others from `FH.shelves` (a word table, 1 to 7).
On the page a row does not move while the list is in use: for 30 seconds after the last
touch a render keeps the arrangement of the page (`keepRows` in the script). A tick from
anywhere only strikes its row through, a new thing from another phone goes to the end (below "Just added", where there are headings), and
what was removed there stays as "off the list". The first open row in sight keeps its height
on the screen. The server's order comes back after the 30 seconds, when the page is hidden
and on reload. Lines the server does not have yet stand on top (`showWaiting`). Clearing the basket
puts every row where the server has it at once.

Allergies come with `U.people` from the viewer's own query (`W.allergy_hints`), and must
never be worded as "safe". `src/47-allergens.lua` compares words: whole ones, and the parts
of German compounds. The page of a recipe has the marks from the shortcode
`recipe-allergies`, inside a `[conditional mrql]` that a share page does not run. The same call shows the
photos of a recipe that has no text (`W.recipe_photos`), before the host says that there is no content.

### Recipes to Google Tasks

`F.google_html` draws the button where the setting `google_client_id` is filled in and she may write, and sets
`env.google`, with which the page loads `public/family-hub-google.js`. On a press that script loads Google's own
(`https://accounts.google.com/gsi/client`), which opens the window and gives an access token, asks the hub for
the tasks and creates them, one request after the other, at `tasks.googleapis.com`.

- **The browser talks to Google, not the server.** So the hub holds no secret and no access to anybody's account, and
  needs no capability more. An op could not wait for Google anyway: `mah.http` is not there in one, and a slow answer would hold up
  the plugin for everybody.
- The op `recipes_tasks` takes `picks` and `eat_<id>` as `recipes_need` does and answers `{tasks: [{title, items}], bare: [names]}`. It
  only looks (`unwritten`). The amounts are those of `W.needed` and the Week page; nothing is added up or left out.
- The window opens before the hub is asked, because a browser allows one only right after a press.
- Google puts a new task first. `previous` names the one before it, and `parent` the recipe.
- `sending` keeps which lines have arrived, and under which ids, so that "Send the rest" goes on behind the last one. When Google asks to
  slow down (429, or 403 with a rate limit as its reason) the script waits 2, 4, 8, 16 and 32 seconds.
- The token, and what is being sent, are variables of that page and stored nowhere.

### Reading with AI

The hub has no connection to an AI. It registers four tasks with the host (`mah.agent.task`): `read`, `recipe`, `ingredients` and
`dinners`. A button calls `mahAgent.run(task, { params, files, resources })` in the browser. The host runs `prepare` of the task,
shows in a window of its own what would go out and to whom, and sends it when somebody presses Send there. The answer comes to
`done`, which checks it and keeps it as a *reading*. On a host without `mah.agent`, or with it switched off, no button is drawn
(`FH.read.status`); an administrator reads why under Administration on Today.

An answer is text of a stranger, read by a machine that can be wrong. So:

- `R.tame` takes out everything that a page would run or follow, and what looks like a shortcode of the host; `R.check` puts each value
  into the type and the bounds of its field, or drops it. What the AI says about a person is a name, and the hub looks up who that is.
- Nothing is written when an answer comes. `R.view` draws it from the reading each time, with what is in the hub at that
  moment: what is there already starts without a tick, and what is not clear is a question that keeps Save shut.
- `read_save` asks `R.view` again inside its transaction. Each entry goes through the op that would have saved it by hand (`A.save`, `move`, `skip`, ...),
  so an entry of a letter and the same one typed end the same. `read_undo` runs their undos in reverse for as long as the reading is
  kept, leaves alone what somebody has changed since, and names it.
- With `check` it writes everything once and rolls it back, so that whatever would be refused is said before the page uploads a photo.
  When a save is refused all the same, or the letter is discarded, the files that the browser names as `fresh` are deleted again
  (`N.left_behind`): only those that are younger than the reading, and that nothing and nobody uses.
- A reading remembers how the hub left each file that was uploaded for it (`put`). The Undo deletes one only while it is still like that and
  nothing else holds it, and never for an account that is limited to one group, which cannot see who else has it. A photo may go from
  entry to entry of a letter; with the last of them it goes from the library. One that somebody has written on, or said who is on it, stays.
- One file holds one paper. `R.filed` says which files of a reading are a paper in the library; `R.files_to` gives such a file to another entry only
  with `does.over`, which stands for "Write this over it". When the page did not know, since the photo was uploaded as a file that
  the library had, `read_save` writes nothing and answers `again`.
- What changes in a series from a day on is a `series` of `R.view`: `move` with `split` divides the entry there even when only the place is new, and with
  `back` a second time after the last day, where all is as before.
- A series that was divided is one series for a letter, whoever takes turns in it: `item.parts` has all entries with the same `meta.series`.
  `P.stretch` says which of them lie in the time that a letter speaks of, `P.changed` for which of these anything is new, and Save asks both
  again. Each part changes by itself (`alone`), so that what comes after it stays; only a last day takes the later ones away.
- An Undo that finds a part gone leaves the rounds before it where they are (`part_of`), since there is nothing they could go back into. What was
  deleted and brought back has another id; every reading that is saved is told (`N.known_as`).
- Her side of a reading (`side`) is kept apart from the answer: ticks, changed fields and answers to questions. A correction by the AI
  (`R.merge`) changes only what she has not touched.
- What goes out besides the photo or the text: today, the first names and roles at home, and for recipes the allergies that
  the hub knows as a food. No surnames, unless two have the same first name, no dates of birth, no other notes about health.

The photos stay on the device (IndexedDB, under the reading's `key`) until Save uploads them. `api/reading` takes the
changes on the page as they are made.

What an AI, or the page behind a link, has given for a recipe, a list or a week is a *reading*
(`src/61-read-tasks.lua`) and stands in the address by its id, so that a redraw, a reload and Back find it:

- The form of a recipe (`week?write=…&read=…`, `week?change=…&read=…`). The server sends the reading as data beside the form, and
  `public/family-hub-read.js` puts values into the fields: never over what she wrote herself, and
  what it put there stays marked (`fh-ai`) until she changes that field. The Save is the same as ever.
- "From recipes" (`shopping?from=recipes&picked=…`, then `shopping?needs=…`). `needs` holds the choice: `2026-12-24` for the dinner
  of that day, `12x4` for the recipe 12 for four, with dots between them. `got` are the ids of readings with ingredients for those
  without any, `flip` the recipes whose "Write it into the recipe" is not as it is by itself. A planned dinner is counted with
  the numbers of the Week page and noted in its plan, so that "Check ingredients" does not ask for it again.
- Ideas for dinners (`week?ideas=…`), beside the plan and never in its fields, which save themselves. Her ticks are kept
  with the reading. A dish that is marked for an allergy at home starts without a tick. `ideas_plan` hands the
  words to `W.plan_week` with an empty `expect`: they are the name of a dish, whatever they say.

### CSS vocabulary

Classes are defined in `src/14-css.lua`: fh-card, fh-family-*, fh-crumb,
fh-title-row, fh-avatar, fh-facts, fh-fact, fh-pill--*, fh-due--*, fh-chip,
fh-muted, fh-actions, fh-btn, fh-notice, fh-list, fh-item, fh-grid, fh-tile,
fh-hub, fh-section, fh-month, fh-kin, fh-sr-only. The share stylesheet scopes every
rule under `.fh-share` and uses no `url()`, `@import` or color-scheme query.

## Setup

Phase 1 finds or creates the 25 shells, tags and relation types (by exact name
and category pair) and caches ids in `cfg_taxonomy`. Phase 2 patches each
carrier in one `mah.db.transaction`, ledger update included. `custom_form_guide` is left out on a host that does not
have it. Saved queries come
last, then events saved with the 0.1 `yearly` checkbox are rewritten to
`repeats`. A host without `list_saved_mrql_queries` or `list_relation_types` is
refused with "this mahresources is too old; update it first".

## Endpoints (under `/v1/plugins/family-hub/`)

- `GET api/status`: any user.
- `POST api/setup`, `POST api/reset` (body `{include_schemas:true}` optional):
  administrators only.
- `POST api/do` (body `{op, ...}`): anyone who may write. Runs one op.
- `POST api/reading` (body `{op, id, ...}`): the account whose reading it is. `change` (ticks, fields and answers), `own_photo`,
  `keep_photo` and `photo` (the small copies). 404 with `gone` once it is no longer kept.
- `POST api/recipe-page` (body `{link}`, or `{link, recipe}` for the ingredients of one that is there, or `{text}`): anyone who may write. Opens the
  link from the server and answers with the id of a reading, or says that an AI would be needed.
- `GET api/parse?text=...`: any user. How the capture box reads a line.
- `GET api/near?photo_days=...`: any user. The memories a photo of these days can join
  (op `photos_join`).
- `GET api/undated?n=...`: any user, but empty for one who may not write. Photos of the album
  without a day that nobody has looked at yet: `{photos: [{id, v, names}], more}`.
- `GET api/known?hash=<sha1>`: any user. The day the library has for this file: `{ok, day}`.
- `GET api/version`: any user. `{version}`, a number (kv `changes`) that every op raises. The
  Week page asks for it every 15 seconds and draws itself anew only when it is another one,
  when the page is shown again, or after five minutes, for changes made outside of the hub.
- `GET api/rules?today=YYYY-MM-DD`: administrators only; diagnostic.

## Tests

- `sh scripts/test-lua.sh`: Lua unit tests (dates, core, setup, capture, ops, double load,
  forms, Lua 5.1 compatibility) against an in-memory fake host. CI runs them a second time with
  `LUA` set to `scripts/host-lua`, which is gopher-lua, the engine of the host. Plain Lua does not
  show what goes wrong only there: `x = f() and y` keeps the old value of the local `x` when `f()`
  gives nothing (end it with `or nil`; `compat_test.lua` looks for these); `gsub` takes no number as its replacement (`tostring` it); what a function assigns
  to a local around it is lost once an error was caught (use a table); `a, b = b, a` gives both the old `b` (use `FH.util.swap`; `compat_test.lua` looks for these, too); `t[#t + 1] = nil` leaves a
  hole that `table.sort` cannot pass; `table.concat(t, sep, i, j)` with `i` behind the end gives the last
  element and not `""`; and in a very large function
  `for a in f():gmatch(...)` loops over the wrong string (put `f()` in a local first).
- `tests/fixtures/ai.ts` is an AI for the specs `read-*.spec.ts`: a server that speaks the protocol of OpenAI, remembers what it was sent and answers
  what the test says. No test needs a key or a network.
- `tests/fixtures/google.ts` is Google for `google-tasks.spec.ts`: its script, its window and the Tasks API, answered in the browser of the test.
- `npx playwright test`: end-to-end against an ephemeral server. Specs that
  need the saved-query and relation-type APIs skip themselves on an older host;
  `old-host.spec.ts` runs only on one.
