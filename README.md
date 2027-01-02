# mahresources-family-hub

A [mahresources](https://github.com/egeozcan/mahresources) plugin that sets up an instance for organizing a household: people, home, vehicles, contracts, recipes, receipts, ID documents and so on. It adds a hub for running the week: what is due today and whose job it is, what needs attention, the week with its dinners, one shopping list, and the memories worth keeping.

![The Family hub page: today and tomorrow by person](docs/screenshots/hub.jpg)

All screenshots in this repository show fictional data.

## What you get

Running setup creates, in one go:

- 25 carriers: 8 group categories, 10 note types and 7 resource categories (table below). Each has a metadata schema, a section layout and a full set of display templates (detail header, card summary, avatar, hover card, list header and more), all generated from one table in the plugin.
- Relation types between the group categories (parent of, partner of, relative of, friend of, lives in, drives, covers and others), each with its inverse.
- Three functional tags: `important` (the hub's Pinned section), `to-file` (the hub's Needs attention and a saved query) and `tax` (a saved query and a Browse tile).
- Nine saved MRQL queries named "Family: ..." (open to-dos by due date, contracts by cancel-by date, ID documents by expiry, receipts by warranty end, vehicles by inspection, trips by start, things to file, tax documents). They take no parameters and are found by the Cmd+K search.
- A create and edit form for each of them: what matters first and called what it means, the rest folded away, with [controls of its own](#the-forms).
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
| Event | group | plans | | Anniversaries, holidays, parties, appointments. May have a time, a last day and company, and repeat, from every day to every year, until a day you name. |
| Project | group | plans | | Renovation, a move, a purchase. Budget and due date. |
| To-do | note | household | | Something to get done, by a day, by somebody (the owner). May repeat. |
| Week Plan | note | plans | | The dinners of one week. The Week page makes it. |
| Recipe | note | household | yes | Servings, times, course, rating, ingredients. From a link, a photo or a pasted text, too. |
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

### The forms

"Edit" and "New" open the form of mahresources, which the hub lays out for each of the 25 types. A to-do asks for its title, who does it, the day and the time, how often it comes back and who helps. "More about repeating", tags, groups and the like are folded away below. What the hub keeps for itself is shown as text under "Filled in by the hub", or not at all, and cannot be broken by hand.

![The form of a to-do: a day with quick choices, and the people at home to tap](docs/screenshots/form_todo.jpg)

- A day has Today, Tomorrow, Saturday and In a week to tap, and says its weekday.
- "With" has the people who live here to tap, "All of us", "They take turns" for what comes again, and a text field for anybody else.
- Days to leave out are added and taken out one by one, bin days are seven buttons, a rating is stars, and what the Shopping page remembers is a list with one thing on each line.
- Opening a form and saving it changes nothing. What a control cannot read, such as "after lunch" for a time, stays as it is until you choose something else.

### The hub

The hub lives at `/plugins/family-hub` and works on a phone. Its pages are Today, Week, Shopping, Memories, People and the next 12 months, linked at the top of each. You may want to set `/plugins/family-hub` as your browser start page.

**One line in, the right thing out.** The box at the top of the hub takes what is on your mind:

| You type | You get |
| --- | --- |
| `Jonas: buy cat litter by Friday` | A to-do for Jonas, due on Friday |
| `piano Lena mondays 17:00 until June` | An event for Lena, every week until the end of June |
| `call the dentist tomorrow 9:00` | A to-do with a time |
| `dinner Thursday: lasagne`, `Friday dinner raclette` | That day's dinner on the Week page. With a time or a person it is an event |
| `recipe pancakes: 200 g flour, 2 eggs` | A recipe with its ingredients |
| `Theo dentist 14 Jan 15:30` | An event for Theo |
| `dentist Friday 15:30, Example Street 4` | An event with its place |
| `swimming every Wed 16:00 for 10 weeks` | A series with an end |
| `Grandma picks up Theo Friday 15:00` | An event in both their days. Grandma is the only grandparent. For another name the box asks "Who is Mum?", and one tap answers it for you, for good |
| `change the water filter every 3 months` | A to-do that comes back once it is done |
| `milk, bread, 2 kg flour` | Three items on the shopping list |
| `cat food` | A shopping item, when it is on a list or was bought before |
| `get milk and dishwasher salt` | Two shopping items. `get Theo from school` stays a to-do |
| `Jonas late shift Mon, Tue and Thu 13:30` | Three events |
| `Jonas next week: early Mon and Tue, off Wed` | His shifts, each on its days. Without a time, one tap takes the hours of the last such shift |
| `Theo swimming Saturday 10-11:30` | An event that ends at 11:30 |
| `Lena dentist Monday 9:00, Theo haircut Wednesday 14:00` | Two events |
| `tacos Friday and pizza Saturday` | Two dinners |
| `lentil soup` | A dinner, when that is one of your recipes. The box asks which evening |
| `headphones for Jonas`, `Christmas present Jonas: headphones` | A gift idea |
| `Buy a birthday present for Jonas` | A to-do of nobody yet. It stays off the shopping list, which Jonas reads |
| `rent every 1st`, `rent first of every month` | A to-do on the first of every month |
| `cellar every last Friday` | A to-do for the last Friday of every month |
| `put ice cream on the list` | Ice cream on the shopping list |
| `drugstore: shampoo` | Shampoo on the list for that store, if you keep one |
| `stuff for lentil soup` | The ingredients of that recipe on the shopping list |
| `eye clinic moved to 14 Jan`, `climbing moved to Thursday 17:30` | The entry that is there moves, of a series one time |
| `Lena led her first 6a today!` | A memory |
| `Paul is Theo's friend`, `Karl and Ute are Jonas's parents` | Who belongs to whom, on the People page. Somebody the hub does not know yet is added |
| `Theo's teacher is called Mrs Example`, `Theo allergic to cashews` | A note about Theo, or one tap adds it to his allergies |

Before you press Add, the box shows how it read the line, and you can correct it. Every change to your plans, dinners, shopping and memories offers Undo.

- **Today** shows today and tomorrow by person and in order of time, yours first. Tick a to-do where it stands; a tap on a name moves it, gives it to somebody else or changes how often it comes. Two or three can take turns with a chore.
- **Needs attention** lists what is overdue, and each row has what clears it: Done, Booked, Renewed, Keep it, Cancelled, Filed.
- **Week** puts seven days side by side, one row per person, with one dinner a day. Add straight onto a day or into somebody's cell. Before a trip, one list skips what repeats while you are away.
- **Dinners** come from your recipes or are typed in any words. What a recipe needs and is not on the shopping list goes there in one press.
- **Shopping** is one list for the household, in the order of your shop, and goes on working without reception once the page is open.
- **People** says who belongs to whom: parents, partners, grandparents, friends, the babysitter. The hub asks one short question at a time and works out the rest, such as whose sister Lena is.
- **Memories** saves a sentence, the people in it and photos in one step, and brings them back: on this day in other years, in an album by month, and as a printed year.
- **Reading with AI** (optional) takes a photo or a PDF of a letter from school, an appointment card, a business card, a receipt or a page of a cookbook, and makes of it what you would have typed. You see and press Send for each thing that goes to the AI, and nothing it answers is saved before you have checked it.
- **Google Tasks** (optional) gets your recipes in one press: each is a task in the list "Shopping", with all its ingredients as subtasks.

![The Week page: seven days, one row per person, a dinner a day](docs/screenshots/week.jpg)

![The shopping list, with what each thing is for](docs/screenshots/shopping.jpg)

A dinner or recipe that names an allergy of somebody at home is marked. That compares words and is no check: **without a mark it says nothing about what is in it**.

![The People page: who lives here, who belongs to the family, and how](docs/screenshots/people.jpg)

### Reading with AI

This part is off until an administrator allows it, and the rest of the hub does not need it. The AI is the one that mahresources is set up with, at home or in the cloud.

| You have | You get |
| --- | --- |
| A letter from school | The trip, the parents' evening and the day off as events, "bring 12 euros" as a to-do, all on one page to check |
| A letter that says "moved to the 14th" | The entry that is there moves |
| An appointment card | An event with its time and place, and the practice with its number under People |
| A business card | A practice or company to tap and call, or a person |
| A shift roster | The shifts of whoever it is for |
| A receipt, a passport, a contract, a doctor's report | The paper filed where it belongs, with its fields filled in |
| A page of a cookbook, a recipe as a PDF | The form of a recipe, filled in |
| A link to a recipe | The same, mostly without any AI: the hub reads what the page says about itself |
| The name of a dish | A recipe suggested for it, marked "not tried yet" |
| A handwritten shopping list | Its things on the list |
| Three recipes | One shopping list of what they need. No AI in that |
| An empty week | Ideas for the open days, to tick |

![The window that shows what is sent to the AI, and to whom, before Send](docs/screenshots/read_send.jpg)

![The page to check what was read: the photo of the letter beside the entries, and one open question](docs/screenshots/read_check.jpg)

- **Nothing goes out by itself.** Each time, a window of mahresources shows all that is sent and to whom, and only its Send button sends it. The plugin cannot press it.
- **Nothing is saved by itself.** What was read stands on a page with the words it was read from. You tick, change and save, and one Undo takes back all of it.
- **As little as it takes.** Along with a letter go the first names of the family and their roles; where two share a first name, their full names. No birthdays, numbers, addresses or health details go along; what a suggested recipe has to leave out goes as the food alone.

### Recipes to Google Tasks

"Send to Google Tasks" stands under "From recipes" on the Shopping page and, for a single recipe, under "Plan it". Everybody uses their own Google account and signs in there in Google's window. The buttons are there once an administrator has given the hub a client ID, which Google has free of charge:

1. Open the [Google Cloud console](https://console.cloud.google.com/), create a project, and enable the "Google Tasks API" in its API library.
2. Set up the consent screen for external users and publish the app, so that it is "In production". While it is in "Testing", only the people you list there can sign in, and each access ends after seven days. Google need not verify the app for a family, but everybody sees the warning "Google hasn't verified this app" the first time and goes on from there ("Advanced").
3. Create an OAuth client of the type "Web application". Under "Authorized JavaScript origins" goes the address of your mahresources without a path, such as `https://hub.example.org`. Google takes https addresses with a public domain name, and `http://localhost` with its port to try it out, but no IP address. It needs no redirect address.
4. Copy the client ID, which ends in `.apps.googleusercontent.com`, into "Google client ID" in the settings of the plugin, on the plugin page of mahresources, and save. The client secret is not needed.

Google can take some minutes, sometimes hours, to know a new client. To turn the feature off, empty the setting.

[docs/using-the-hub.md](docs/using-the-hub.md) describes each page in detail.

Who the hub is planned for, and what she needs from it, is written down in [docs/personas/mira.md](docs/personas/mira.md).

A small "Family" block in the global sidebar links to the hub and the main lists. Every generated detail header carries a breadcrumb back to the hub and to the filtered list.

![A contract detail page](docs/screenshots/detail_contract.jpg)

![The contracts list with its overview](docs/screenshots/list_contracts.jpg)

## Install

You need a mahresources build that includes the Lua saved-query API (`mah.db.create_saved_mrql_query` and its siblings) and the relation-type list and get APIs. The Shopping page also needs the note block functions (`mah.db.create_note_block` and `update_note_block`); on a build without them it shows the list but cannot change it. The People page needs `mah.db.list_group_relations`; on a build without it the page lists everybody and says what is missing. On a build without the saved-query API the plugin loads, but setup refuses with "this mahresources is too old; update it first" and creates nothing. The hub and `GET /v1/plugins/family-hub/api/status` say the host is too old.

1. In the plugin manager, install from the git URL `https://github.com/egeozcan/mahresources-family-hub`. Git install must be allowed on the server (https is allowed by default).
2. Enable the plugin and approve its capabilities: `db:read`, `db:write`, `kv`, `api`, `pages`, `render` and `inject`. Three more are optional, and each only adds something:
   - `agent` for [Reading with AI](#reading-with-ai). It needs a mahresources that has `mah.agent`, a provider and a model chosen for "Requests from plugins" in the administrator's settings, and a page opened over https.
   - `http` for a recipe from its link. The hub fetches that one page when somebody asks for it, and nothing else.
   - `actions` for "Read into the Family hub with AI" at a picture or PDF of the library.
3. Sign in as an administrator and open `/plugins/family-hub`. Until setup has run, the page shows a "Set up Family hub" button. Click it. Setup takes a few seconds and reports what it created. The same action is `POST /v1/plugins/family-hub/api/setup`.

The layout of [the forms](#the-forms) needs a mahresources that knows `form` in a Section Config and `x-form` in a schema. An older one shows its own long form, with the controls of the hub in it if it has `mah.meta_editor`.

A later plugin version that widens the capabilities waits for an administrator to approve the update. One that adds optional ones, as 0.4 does, goes on working without them until an administrator allows them on the plugin page.

Setup needs an administrator. Everyone else sees the hub once it has run; with the setup missing they see a notice asking an administrator to run it.

## Upgrading

Setup is idempotent. Run it again after updating the plugin. Setup records the plugin version it ran under, and after an update the hub shows administrators "Family hub was updated; run setup again" with a setup button:

- A re-run with nothing to change changes nothing.
- Coming from 0.4, setup lays out [the forms](#the-forms): it writes the schema, the section configuration and the guide of each type. Where you have edited a schema or a section configuration, yours is kept, and that form stays as it was until you reset it with the schemas.
- Coming from 0.3, setup finds nothing else to change. [Reading with AI](#reading-with-ai) starts once an administrator has allowed it.
- Coming from 0.2, setup adds the relation types for relatives and friends. Until an administrator has run it again, as every page of the hub says then, the People page keeps the other ties, and a line such as `Paul is Theo's friend` becomes a note that says why.
- Coming from 0.1, setup also rewrites the "every year" checkbox of your events to the new Repeats field, and says how many it moved.
- The plugin keeps a ledger (in its key-value store) of a hash of every field it wrote. On a re-run it rewrites a field only when the field is empty or still equals what the plugin last wrote. A field you edited is left alone and reported as "kept (customized)".
- An existing category or note type with the same name that the plugin did not create is adopted: only its empty fields are filled.
- A saved query you edited is kept. One whose text still equals what the plugin wrote is updated.
- Reset: administrators get a collapsed "Administration" footer at the bottom of the hub with a Reset templates button (it asks to confirm, and a checkbox also resets the field schemas). The same thing as an API call: `POST /v1/plugins/family-hub/api/reset` (administrator only) rewrites the bundled templates over your edits. With `{"include_schemas": true}` it also rewrites the metadata schemas and the saved queries. Use it to get back to the bundled version.
- If the plugin's key-value store is wiped, the ledger is gone. Every non-empty field then counts as customized, and only Reset applies bundled updates.

## Feature matrix

| mahresources feature | Where Family hub uses it |
| --- | --- |
| Metadata schemas with enums, dates, money | Every carrier. Dates, statuses and money drive badges, the hub and the saved queries. |
| Form layout (`form` in the section configuration, `x-form` and `readOnly` in the schema) | The create and edit forms of all 25 carriers. |
| Metadata editors (`mah.meta_editor`), form guide | Seven controls for days, times, people, lists and stars, and a sentence above most forms with the quicker way in the hub. |
| Section configuration | Metadata JSON hidden on all carriers. The native Relations panel is off on group carriers because their footer renders `[relations]`. |
| Template slots (header, sidebar, summary, avatar, hover card, panel summary, MRQL result, cell, lightbox, list header, detail footer) | Generated for all 25 carriers. |
| Inline editing (`[meta editable]`, `[pills]`, `[datetime]`) | The facts grid of every detail header. The five shareable note types keep their editors in the sidebar, because their public header is read-only. |
| `[mrql]`, `[lazy]`, `[tabs]`, `[similar]` | Detail footers (documents, notes, photos, ID documents). |
| `[relations]` and typed relation types | Group footers and the Person tabs. The People page reads and writes those between people. |
| `[conditional]`, `[calc]`, value formats (`relative`, `age`, `currency`, `duration`) | Headers: ages, yearly cost, remaining budget, "since" lines. |
| Plugin shortcodes | `due` (countdown badge), `list-overview` (list header summary), `who` (the people of a memory), `album` (from a person to their album) and `kin` (who belongs to a person). |
| Saved MRQL queries | Nine "Family: ..." queries. |
| Tags | `important`, `to-file`, `tax`. |
| `ApplyTemplatesToShares` and custom header CSS | The five shareable note types render a public-safe header on share pages. |
| Auto-detect rules | Optional: the "Auto-categorize photos" setting files JPEG and HEIC images as Photo. Off by default, and it also catches photographed receipts. Toggling the setting takes effect on the next setup run, which writes or clears the rules on the Photo category (a rule you edited yourself is kept). |
| Plugin pages, sidebar injection, kv, plugin API | The hub and its pages, the ops behind their buttons, the sidebar block, the ledger, setup and reset. |
| AI requests (`mah.agent`), optional | Reading a letter, a card, a recipe or a list, a suggested recipe, ideas for dinners. |
| Outbound HTTP (`mah.http`), optional | The page of a recipe, when somebody asks for it. |
| Plugin settings | "Auto-categorize photos", and the client ID for [Google Tasks](#recipes-to-google-tasks). |
| Actions (`mah.action`), optional | "Read into the Family hub with AI" at a picture or PDF. |
| Note blocks (`mah.db.create_note_block`) | The shopping list, a Todos block. |
| Native note start and end dates | Itinerary and Visit Log. |

Query cost of each generated slot is in [docs/costs.md](docs/costs.md).

## Things to know

- Sensitive meta is visible to everyone who can open the entity. Health details, blood type, insurance numbers, customer numbers, VINs and meter readings are kept out of cards, hover cards and shared note headers, but anyone signed in who can open a Person or a Contract sees them on its detail page. Only share pages hide them. One exception: an allergy of a parent, partner or child is named, with the first name, at the dinners, recipes and shopping items it may concern (Today, Week, Shopping, the page of a recipe), for everyone who can open that Person.
- Who belongs to whom is kept as relations of mahresources, which editors and administrators can change, in the hub and on the page of the relation. An account that is limited to one group sees the ties between the people it can open, and no others.
- What you send to an AI is with its provider, under that provider's terms. The window before it shows all of it and names the provider.
- "Send to Google Tasks" goes from your browser to Google, not through the server: the names of the recipes, their ingredients and the address of the hub. Google's script is loaded when you press the button, not before. The permission Google asks for covers all your tasks, because there is none for a single list; the hub looks only at the names of your lists, and adds to "Shopping". The access lasts about an hour, is kept in the open page alone and is gone when you leave it. Under "Third-party apps" in your Google account you can take the permission back.
- An AI misreads. The hub checks days, dates and names where it can and asks where it is not sure, but an amount or a phone number that was read wrong looks like one that was read right. That is what the page to check is for.
- A missing allergy mark at a dinner proves nothing. Only the words of the dish and its ingredients are compared with the words of the allergy.
- Ticks and lines that could not be sent wait unencrypted in the browser of that device, for that account, until it opens the hub again (100 at most). So do dinners. Other forms are not kept: they say that the connection was lost.
- Gift ideas are not secret. A Gift Idea shows on the hub's lists and in search like any note, and the recipient can open it if they can open notes. The hub's Pinned section leaves gift ideas out, nothing more.
- A shared note's title and description are public. Setup styles the five shareable note types so the header shows only public-safe facts, but sharing publishes the whole note, so name shared notes accordingly. Shopping lists are not shareable here, because anyone with the link can tick items.
- Run setup when nobody is mid-edit. Setup updates categories and note types, and on Postgres it waits for running updates to finish (up to a few seconds). A carrier that times out is reported as failed, and a re-run finishes it.
- Edits to note-type templates, made by editors through the UI, show as "kept (customized)" at the next setup. Only Reset restores the bundled version.
- Version-aware expiry is v2: a new version of a file that you upload in mahresources itself keeps the old `expires_on` until someone edits it. (A new passport that is read with AI takes the place of the old one, whose expiry date goes.)
- Buttons, the box and the pages for shopping, dinners and memories need a signed-in user who may write. Guests and other limited users see no plugin pages, unless an administrator turns on "Allow limited users" for the plugin.
- A repeating to-do is one note that moves on when it is ticked. It keeps the days of its last hundred rounds and whose they were, and no more.
- Attention is pull-only. There are no notifications or schedules; the hub helps only when someone opens it.
- Money is formatted as EUR and the time zone for ages is Europe/Berlin. Both are constants at the top of `src/00-manifest.lua`. Change them, rebuild and re-run setup.
- Notes and files outside the 25 carriers have no breadcrumb. The Inbox section and the sidebar block are the way back to the hub.

### Deliberate omissions

- Series and `[adjacent]`: households rarely have ordered sets.
- `[pivot]`: the contract summary covers it.
- Scheduled jobs: attention is pull-only by design. The hub goes to the internet only when somebody asks it to fetch the page of a recipe, to an AI only when somebody presses Send, and your browser to Google only when you press "Send to Google Tasks".
- Google Tasks the other way round: what you tick there is not ticked in the hub, and the hub's own shopping list is not sent.
- Seeded note blocks: a note type cannot predefine blocks, so a Checklist you create by hand shows a hint to add a Todos block. The Shopping page adds its own.
- A weekly review, a sheet to print for the babysitter, planning a birthday or a trip backwards from its date, and a calendar feed. They are the next items on [the persona's list](docs/personas/mira.md), after the ten the hub covers.
- A birthday is recorded on the Person only, so the Event category does not duplicate it.
- No derived notice-period date for contracts: MRQL cannot compute one, so the hub and the saved queries would disagree. Contracts use one explicit `cancel_by` date.

### When the plugin is disabled

The generated templates and the stylesheet live in the categories, so cards, headers, forms and share pages keep their layout. What goes away is everything that needs the plugin VM: the `due` badges and list overviews render empty, the forms have plain fields in place of the controls, the hub, its pages and the sidebar block disappear, and the setup and reset endpoints stop answering. Re-enable the plugin to get them back.

## Tests and development

`plugin.lua` is built from `src/*.lua`. Never edit it by hand: the built file is committed because git install needs it, and CI fails when it is stale.

    sh scripts/build.sh           # rebuild plugin.lua
    sh scripts/build.sh --check   # fail when plugin.lua is stale
    luacheck plugin.lua src tests/lua
    sh scripts/test-lua.sh        # Lua unit tests (any Lua 5.1 or newer)
    go build -C scripts/host-lua -o /tmp/host-lua . && LUA=/tmp/host-lua sh scripts/test-lua.sh   # the same in the host's engine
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
