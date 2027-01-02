-- The taxonomy: 25 carriers (8 group categories, 10 note types, 7 resource
-- categories) with their meta fields, plus the relation types, tags and saved
-- query definitions. Everything is data. Setup turns each carrier spec into a
-- MetaSchema, a SectionConfig and (through FH.templates) its template slots.
--
-- Carrier spec shape, shared with the template and hub code:
--   key          snake_case, unique across all kinds; the key in cfg_taxonomy
--   kind         "group" | "note" | "resource"
--   name         exact host name ("Gift Idea")
--   plural       display plural ("Gift ideas")
--   emoji        default avatar glyph
--   family       accent family: "people" | "household" | "admin" | "plans"
--   description  one sentence, written to the host entity
--   fields       ordered array of field specs (below)
--   hub          true when the hub reads this carrier
--   shareable    notes only: ApplyTemplatesToShares is on
--   section_config  table, or nil
--   form         how its create and edit form is laid out (FH.schema):
--     owner        what the owner is called there
--     owner_state  "more" puts the owner under "More fields"
--     others       what the linked groups are called; without it they are under "More fields"
--     dates        notes only: the note's own start and end are asked for
--     groups       parts that fold, ordered: { { key, title } }
--
-- Field spec shape:
--   key, label, type          type: string | date | boolean | number | integer
--                             | uri | email | enum | array_enum | object
--                             | array_object
--   format       display hint for templates: date | currency | link | email
--                | pill | pills | bool | text (derived when omitted)
--   options      enum / array_enum: array of { value, label, color }
--   fields       object / array_object: nested field specs
--   card         true when the field is safe on hover cards, summaries, list
--                cells and MRQL cards
--   key_fact     true when the detail header's fact grid leads with it
--   sensitive    true for fields that appear only on the detail page and never
--                on a share-eligible header
--   description  help text written into the schema
--                (what stands in "(Written ...)" at its end is for a plain text
--                field; a control of FH.editors leaves it out)
--   min, max, max_length   schema constraints
--   half         true: two of these after one another share a line of the form
--   form_group   the folding part of the form it stands in (form.groups)
--   by_hub       true: the hub writes it. The form shows it as text, in a part of its own
--   internal     true: the hub writes it and it means nothing to a reader. The form leaves it out
--   editor       the control that changes it in the form (src/32-editors.lua)

FH.fields = FH.fields or {}
-- Data tables are rebuilt on every load, so running plugin.lua twice (discovery,
-- then load) never appends to them twice.
FH.carriers = {}
FH.carrier = {}
FH.schema = FH.schema or {}

local F = FH.fields

-- ---------------------------------------------------------------------------
-- Field constructors
-- ---------------------------------------------------------------------------

local function field(key, label, ftype, o)
    local f = { key = key, label = label, type = ftype }
    for k, v in pairs(o or {}) do f[k] = v end
    return f
end

-- An enum option. Machine values are stable snake_case; labels are display text.
function F.opt(value, label, color)
    return { value = value, label = label, color = color }
end

function F.string(key, label, o) return field(key, label, "string", o) end
function F.date(key, label, o) return field(key, label, "date", o) end
function F.boolean(key, label, o) return field(key, label, "boolean", o) end
function F.integer(key, label, o) return field(key, label, "integer", o) end
function F.uri(key, label, o) return field(key, label, "uri", o) end
function F.email(key, label, o) return field(key, label, "email", o) end
function F.enum(key, label, options, o)
    local f = field(key, label, "enum", o)
    f.options = options
    return f
end
function F.array_enum(key, label, options, o)
    local f = field(key, label, "array_enum", o)
    f.options = options
    return f
end
function F.object(key, label, fields, o)
    local f = field(key, label, "object", o)
    f.fields = fields
    return f
end
function F.array_object(key, label, fields, o)
    local f = field(key, label, "array_object", o)
    f.fields = fields
    return f
end

-- Money is a number of the plugin currency, never negative.
function F.money(key, label, o)
    local f = field(key, label, "number", o)
    f.money = true
    f.min = 0
    f.description = f.description or (FH.CURRENCY)
    return f
end

local opt = F.opt

local STATUS_COLORS = {
    grey = "#57534e",
    blue = "#1d4ed8",
    amber = "#b45309",
    green = "#15803d",
    red = "#b91c1c",
}
FH.STATUS_COLORS = STATUS_COLORS

-- ---------------------------------------------------------------------------
-- Carrier definitions
-- ---------------------------------------------------------------------------

local function carrier(spec)
    FH.carriers[#FH.carriers + 1] = spec
    FH.carrier[spec.key] = spec
end

local WEEKDAY_OPTIONS = {
    opt("monday", "Monday"), opt("tuesday", "Tuesday"), opt("wednesday", "Wednesday"),
    opt("thursday", "Thursday"), opt("friday", "Friday"), opt("saturday", "Saturday"),
    opt("sunday", "Sunday"),
}
FH.WEEKDAY_OPTIONS = WEEKDAY_OPTIONS

-- How often a dated entry comes back. The values are the frequencies of
-- FH.dates.next_repeat.
local REPEAT_OPTIONS = {
    opt("daily", "Every day"), opt("other_day", "Every other day"), opt("third_day", "Every 3 days"), opt("four_day", "Every 4 days"), opt("five_day", "Every 5 days"), opt("six_day", "Every 6 days"),
    opt("weekdays", "Every weekday"), opt("weekly", "Every week"), opt("ten_day", "Every 10 days"), opt("biweekly", "Every 2 weeks"),
    opt("three_weekly", "Every 3 weeks"), opt("four_weekly", "Every 4 weeks"), opt("five_weekly", "Every 5 weeks"),
    opt("six_weekly", "Every 6 weeks"), opt("eight_weekly", "Every 8 weeks"), opt("monthly", "Every month"),
    opt("month_weekday", "Every month, such as first Friday"), opt("month_last", "Every month, such as last Friday"),
    opt("two_monthly", "Every 2 months"), opt("quarterly", "Every 3 months"), opt("half_yearly", "Every 6 months"), opt("yearly", "Every year"), opt("two_yearly", "Every 2 years"),
}
FH.REPEAT_OPTIONS = REPEAT_OPTIONS

-- Groups ---------------------------------------------------------------------
-- Every group carrier turns the host's native Relations panel off because its
-- generated detail footer renders [relations] itself (see FH.templates).

carrier({
    key = "person", kind = "group", name = "Person", plural = "People",
    emoji = "🧑", family = "people", hub = true,
    description = "A member of the household, a relative or a friend.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner_state = "more", groups = { { "more", "Health and sizes" } } },
    fields = {
        F.date("birthday", "Birthday", { card = true, key_fact = true,
            description = "If the birth year is unknown, enter any date and tick the box below. 1904 is a leap year, so February 29 works." }),
        F.boolean("year_unknown", "Birth year unknown", { description = "Hides the age and ignores the year typed above." }),
        F.enum("role", "Role", {
            opt("parent", "Parent"), opt("child", "Child"), opt("partner", "Partner"),
            opt("grandparent", "Grandparent"), opt("relative", "Relative"),
            opt("friend", "Friend"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.string("emoji", "Emoji", { max_length = 16, card = true, description = "Shown as the avatar.", half = true }),
        F.string("called", "Also called", { max_length = 100, description = "Other names the whole family uses, for example Granny. The hub understands them in a typed line. Who Mum is, it asks each of you." }),
        F.string("phone", "Phone", { card = true, half = true }),
        F.email("email", "Email", { card = true, half = true }),
        F.object("health", "Health", {
            F.string("allergies", "Allergies", { sensitive = true }),
            F.enum("blood_type", "Blood type", {
                opt("a_pos", "A+"), opt("a_neg", "A-"), opt("b_pos", "B+"), opt("b_neg", "B-"),
                opt("ab_pos", "AB+"), opt("ab_neg", "AB-"), opt("o_pos", "O+"), opt("o_neg", "O-"),
            }, { sensitive = true }),
            F.string("insurer", "Health insurer"),
            F.string("insurance_number", "Insurance number", { sensitive = true }),
        }, { sensitive = true, form_group = "more" }),
        F.object("sizes", "Sizes", {
            F.string("clothing", "Clothing size"),
            F.string("shoe", "Shoe size"),
        }, { form_group = "more" }),
    },
})

carrier({
    key = "residence", kind = "group", name = "Residence", plural = "Residences",
    emoji = "🏠", family = "household", hub = true,
    description = "A home: where the household lives, or a holiday home.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner_state = "more", groups = { { "meters", "Wi-Fi and meters" } } },
    fields = {
        F.enum("kind", "Kind", {
            opt("apartment", "Apartment"), opt("house", "House"),
            opt("holiday_home", "Holiday home"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("address", "Address", { card = true, key_fact = true }),
        F.string("landlord", "Landlord", { half = true }),
        F.string("landlord_phone", "Landlord phone", { half = true }),
        F.date("moved_in", "Moved in", { key_fact = true }),
        F.array_enum("trash_days", "Bin days", WEEKDAY_OPTIONS, { description = "The weekdays the bins go out.", editor = "weekdays" }),
        F.string("wifi_name", "Wi-Fi name", { form_group = "meters", half = true }),
        F.string("electricity_meter", "Electricity meter", { sensitive = true, form_group = "meters", half = true }),
        F.string("gas_meter", "Gas meter", { sensitive = true, form_group = "meters", half = true }),
        F.string("water_meter", "Water meter", { sensitive = true, form_group = "meters", half = true }),
    },
})

carrier({
    key = "vehicle", kind = "group", name = "Vehicle", plural = "Vehicles",
    emoji = "🚗", family = "household", hub = true,
    description = "A car, bike or other vehicle the household owns.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner = "Whose it is" },
    fields = {
        F.enum("kind", "Kind", {
            opt("car", "Car"), opt("motorbike", "Motorbike"), opt("bike", "Bike"),
            opt("e_bike", "E-bike"), opt("scooter", "Scooter"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("make_model", "Make and model", { card = true, key_fact = true }),
        F.string("plate", "Plate", { card = true, key_fact = true, half = true }),
        F.string("vin", "VIN", { sensitive = true, half = true }),
        F.date("next_inspection", "Next inspection", { card = true, key_fact = true }),
        F.date("booked_for", "Appointment on", { description = "Booked already: the hub stops asking until that day." }),
        F.date("next_service", "Next service", { key_fact = true }),
    },
})

carrier({
    key = "contract", kind = "group", name = "Contract", plural = "Contracts",
    emoji = "📄", family = "admin", hub = true,
    description = "An insurance, utility, subscription or other recurring agreement.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner = "Whose it is" },
    fields = {
        F.enum("kind", "Kind", {
            opt("insurance", "Insurance"), opt("utilities", "Utilities"),
            opt("internet_phone", "Internet & phone"), opt("streaming", "Streaming"),
            opt("membership", "Membership"), opt("loan", "Loan"), opt("rent", "Rent"),
            opt("other", "Other"),
        }, { card = true, half = true }),
        F.enum("status", "Status", {
            opt("active", "Active", STATUS_COLORS.green),
            opt("cancelled", "Cancelled", STATUS_COLORS.amber),
            opt("ended", "Ended", STATUS_COLORS.grey),
        }, { card = true, key_fact = true, description = "A contract with no status counts as active.", half = true }),
        F.string("provider", "Provider", { card = true, key_fact = true, half = true }),
        F.string("customer_number", "Customer number", { sensitive = true, half = true }),
        F.money("cost", "Cost", { card = true, key_fact = true,
            description = FH.CURRENCY .. ", per billing period.", half = true }),
        F.enum("billing", "Billing", {
            opt("monthly", "Monthly"), opt("quarterly", "Quarterly"), opt("yearly", "Yearly"),
        }, { key_fact = true, description = "A contract with no billing period counts as monthly.", half = true }),
        F.date("starts_on", "Starts on", { half = true }),
        F.date("renews_on", "Renews on", { key_fact = true, half = true }),
        F.date("cancel_by", "Cancel by", { card = true, key_fact = true,
            description = "The last day to cancel. Reminders and the hub use this date." }),
        F.boolean("auto_renews", "Renews automatically"),
        F.uri("portal_url", "Customer portal"),
    },
})

carrier({
    key = "institution", kind = "group", name = "Institution", plural = "Institutions",
    emoji = "🏛️", family = "admin", hub = false,
    description = "A school, doctor, authority, bank or employer.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner_state = "more" },
    fields = {
        F.enum("kind", "Kind", {
            opt("school", "School"), opt("kindergarten", "Kindergarten"), opt("doctor", "Doctor"),
            opt("dentist", "Dentist"), opt("hospital", "Hospital"), opt("authority", "Authority"),
            opt("bank", "Bank"), opt("employer", "Employer"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("contact_person", "Contact person", { card = true }),
        F.string("phone", "Phone", { card = true, key_fact = true, half = true }),
        F.email("email", "Email", { half = true }),
        F.uri("website", "Website"),
        F.string("address", "Address", { key_fact = true }),
        F.string("opening_hours", "Opening hours"),
        F.string("client_number", "Client number", { sensitive = true }),
    },
})

carrier({
    key = "trip", kind = "group", name = "Trip", plural = "Trips",
    emoji = "✈️", family = "plans", hub = true,
    description = "A journey, from the first idea to the booked plan.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner_state = "more" },
    fields = {
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("planned", "Planned", STATUS_COLORS.blue),
            opt("booked", "Booked", STATUS_COLORS.green),
            opt("done", "Done", STATUS_COLORS.grey),
        }, { card = true, key_fact = true }),
        F.string("destination", "Destination", { card = true, key_fact = true }),
        F.date("starts_on", "Starts on", { card = true, key_fact = true, half = true }),
        F.date("ends_on", "Ends on", { key_fact = true, half = true }),
        F.string("with", "Who travels", { max_length = 200, key_fact = true, description = "Nobody chosen means everybody. (Written Mira, Theo.)", editor = "people" }),
        F.money("budget", "Budget", { key_fact = true, half = true }),
        F.money("spent", "Spent", { key_fact = true, half = true }),
        F.array_object("bookings", "Bookings", {
            F.string("what", "What"),
            F.string("code", "Booking code", { sensitive = true }),
            F.uri("url", "Link"),
        }, { sensitive = true }),
        F.string("goes_on", "Goes on at home", { description = "What repeats and is not skipped while you are away, separated by semicolons. The hub fills it in.", by_hub = true }),
        -- `skipped`, which rounds the hub left out because of it, is no field: the page would show ids.
    },
})

carrier({
    key = "event", kind = "group", name = "Event", plural = "Events",
    emoji = "🎉", family = "plans", hub = true,
    description = "An appointment, a practice, a shift, a party or a holiday. The owner is the person it is about. Birthdays live on the Person.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner = "Who it is about", groups = { { "repeat", "More about repeating" } } },
    fields = {
        F.enum("kind", "Kind", {
            opt("appointment", "Appointment"), opt("activity", "Activity"), opt("shift", "Work or shift"),
            opt("party", "Party"), opt("holiday", "Holiday"), opt("anniversary", "Anniversary"),
            opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.date("date", "Date", { card = true, key_fact = true, half = true, editor = "day" }),
        F.date("ends_on", "Last day", { key_fact = true, description = "Only for an event of several days.", half = true }),
        F.string("time", "Time", { max_length = 5, card = true, key_fact = true, description = "Leave empty for an all-day event. (Written 15:30.)", half = true, editor = "clock" }),
        F.string("time_to", "Ends at", { max_length = 5, key_fact = true, description = "The hub counts an hour without it, and eight for a shift. (Written 17:00.)", half = true, editor = "clock" }),
        F.string("with", "With", { max_length = 100, key_fact = true, description = "Who comes along or takes them. The hub shows it to both. (Written Jonas, Mira.)", editor = "people" }),
        F.string("location", "Location", { card = true, key_fact = true }),
        F.enum("repeats", "Repeats", REPEAT_OPTIONS, { key_fact = true, description = "Counted from the date above.", half = true }),
        F.date("repeats_until", "Repeats until", { description = "Leave empty when it has no end.", half = true }),
        F.enum("turns_by", "Turns change", { opt("time", "Every time"), opt("week", "Every week") }, { description = "For what comes every day and two or more take turns to go along to. They change every time when this is empty.", form_group = "repeat" }),
        F.string("skips", "Not on", { description = "Days on which a repeating event does not take place. (Written 2026-12-23, 2026-12-30.)", editor = "days", form_group = "repeat" }),
        F.string("called_off", "Called off on", { description = "Days it was skipped, which the Week page shows. The hub fills it in.", by_hub = true }),
        F.string("goes_on", "Goes on meanwhile", { description = "Of holidays: what repeats and is not skipped on these days, separated by semicolons. The hub fills it in.", by_hub = true }),
        F.string("series", "Part of", { description = "The same for the parts of one series that changed on the way. The hub fills it in.", internal = true }),
        F.integer("round_of", "One time of", { description = "The repeating entry it stands in for once. The hub fills it in.", internal = true }),
        F.date("round", "In place of", { description = "The day it would have been. The hub fills it in.", by_hub = true }),
        F.string("usual", "Usually", { max_length = 40, description = "When it takes place as a rule. The hub fills it in.", by_hub = true }),
    },
})

carrier({
    key = "project", kind = "group", name = "Project", plural = "Projects",
    emoji = "🛠️", family = "plans", hub = true,
    description = "Something to get done: renovation, move, a purchase.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    form = { owner_state = "more" },
    fields = {
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("active", "Active", STATUS_COLORS.blue),
            opt("paused", "Paused", STATUS_COLORS.amber),
            opt("done", "Done", STATUS_COLORS.green),
        }, { card = true, key_fact = true, half = true }),
        F.date("due", "Due", { card = true, key_fact = true, half = true }),
        F.money("budget", "Budget", { key_fact = true, half = true }),
        F.money("spent", "Spent", { key_fact = true, half = true }),
    },
})

-- Notes ------------------------------------------------------------------------

carrier({
    key = "todo", kind = "note", name = "To-do", plural = "To-dos",
    emoji = "☑️", family = "household", hub = true, shareable = false,
    description = "One job for one person. The owner is whoever does it.",
    section_config = { metaJson = false },
    form = { owner = "Who does it", groups = { { "repeat", "More about repeating" } } },
    fields = {
        F.date("due", "Due", { card = true, key_fact = true, half = true, editor = "day" }),
        F.string("time", "Time", { max_length = 5, card = true, key_fact = true, description = "(Written 09:00.)", half = true, editor = "clock" }),
        F.enum("status", "Status", {
            opt("open", "Open", STATUS_COLORS.blue),
            opt("done", "Done", STATUS_COLORS.green),
        }, { card = true, key_fact = true, description = "A to-do with no status counts as open." }),
        F.enum("repeats", "Repeats", REPEAT_OPTIONS, { card = true, key_fact = true, description = "Ticked off, it moves on to the next one.", half = true }),
        F.date("repeats_until", "Repeats until", { description = "Leave empty when it has no end.", half = true }),
        F.string("with", "With", { max_length = 100, key_fact = true, description = "Who does it as well. The hub shows it to both. (Written Jonas, Mira.)", editor = "people" }),
        F.enum("turns_by", "Turns change", { opt("time", "Every time"), opt("week", "Every week") }, { description = "For a job of every day that two or more take in turns. They change every time when this is empty.", form_group = "repeat" }),
        F.string("skips", "Not on", { description = "Rounds that are left out. (Written 2026-12-23, 2026-12-30.)", editor = "days", form_group = "repeat" }),
        F.boolean("let_go", "Let go when missed", { description = "A day after it was due it is no use any more, and the next one is up. For a bag that is packed for something.", form_group = "repeat" }),
        F.boolean("from_done", "Counted from the day it was done", { description = "For what comes every so often and on no day of its own, such as the kettle every six weeks. Done late, the next one is as far off as ever.", form_group = "repeat" }),
        F.date("done_on", "Last done", { key_fact = true, by_hub = true }),
        F.string("done_by", "Last ticked by", { max_length = 200, key_fact = true, by_hub = true }),
        F.string("rounds", "Done before", { max_length = 6000, description = "Each round of something that repeats: the day it was due, the day it was done if that is another one, and whose it was. The hub fills it in.", by_hub = true }),
        F.string("called_off", "Called off on", { description = "Rounds that were skipped, which the Week page shows. The hub fills it in.", by_hub = true }),
        F.string("moved", "This round was moved", { max_length = 40, description = "From and to, filled in by the hub. The next round keeps its usual day.", by_hub = true }),
        F.string("usually", "Usually done by", { max_length = 200, description = "Filled in by the hub while somebody else covers one round.", by_hub = true }),
        F.date("round", "In place of", { description = "The day it would have been. The hub fills it in.", by_hub = true }),
        F.string("usual", "Usually", { max_length = 40, description = "When it takes place as a rule. The hub fills it in.", by_hub = true }),
        F.date("repeat_from", "Repeats counted from", { description = "Only for a day some months lack: the 31st stays the 31st. The hub fills it in.", by_hub = true }),
        F.date("over_after", "Over after", { description = "For what somebody does while you are away. The hub fills it in.", by_hub = true }),
        F.string("series", "Part of", { description = "The same for the parts of one series that changed on the way. The hub fills it in.", internal = true }),
        F.integer("round_of", "One time of", { description = "The repeating entry it stands in for once. The hub fills it in.", internal = true }),
        F.integer("bins_of", "Bin day of", { description = "The residence whose bins this is about, filled in by the hub.", internal = true }),
        F.string("done_undo", "Before the last tick", { max_length = 4000, description = "What the hub puts back when that tick is taken back. Filled in by the hub.", internal = true }),
    },
})

carrier({
    key = "week_plan", kind = "note", name = "Week Plan", plural = "Week plans",
    emoji = "🗓️", family = "plans", hub = false, shareable = false,
    description = "The dinners of one week, and a few lines about how it went. The Week page of the hub writes it.",
    section_config = { metaJson = false },
    form = { owner_state = "more" },
    fields = {
        F.date("week_of", "Week of", { card = true, key_fact = true, description = "The Monday of the week." }),
        F.object("dinners", "Dinners", {
            F.string("monday", "Monday"), F.string("tuesday", "Tuesday"), F.string("wednesday", "Wednesday"),
            F.string("thursday", "Thursday"), F.string("friday", "Friday"), F.string("saturday", "Saturday"),
            F.string("sunday", "Sunday"),
        }, { key_fact = true, description = "A dinner named like a recipe links to that recipe." }),
        F.string("on_list", "Put on the shopping list", { max_length = 6000, description = "Ingredients of these dinners. The Week page does not offer them twice. (Written with semicolons.)", editor = "lines" }),
        F.object("dinners_by", "Planned by", {
            F.string("monday", "Monday"), F.string("tuesday", "Tuesday"), F.string("wednesday", "Wednesday"),
            F.string("thursday", "Thursday"), F.string("friday", "Friday"), F.string("saturday", "Saturday"),
            F.string("sunday", "Sunday"),
        }, { description = "Who put each dinner there. Filled in by the hub.", by_hub = true }),
        F.string("on_list_stays", "Stays on the shopping list", { max_length = 6000, description = "The part of it that was typed by hand. A changed dinner does not take it off again. Filled in by the hub.", by_hub = true }),
        F.string("on_list_bought", "Bought", { max_length = 6000, description = "The part of it that is bought. Filled in by the hub.", by_hub = true }),
        F.string("left_out", "Left out", { max_length = 6000, description = "Ingredients that were at home that week. Filled in by the hub.", by_hub = true }),
        F.string("recipes", "Recipes", { max_length = 4000, description = "Which recipes these dinners name, so that a recipe with a new name stays planned. Filled in by the hub.", internal = true }),
    },
})

carrier({
    key = "recipe", kind = "note", name = "Recipe", plural = "Recipes",
    emoji = "🍳", family = "household", hub = true, shareable = true,
    description = "A dish: ingredients and steps.",
    section_config = { metaJson = false },
    form = { owner_state = "more" },
    fields = {
        F.enum("course", "Course", {
            opt("starter", "Starter"), opt("main", "Main"), opt("side", "Side"),
            opt("dessert", "Dessert"), opt("baking", "Baking"), opt("breakfast", "Breakfast"),
            opt("drink", "Drink"), opt("snack", "Snack"),
        }, { card = true, key_fact = true, half = true }),
        F.integer("servings", "Servings", { min = 1, card = true, key_fact = true, half = true }),
        F.integer("prep_minutes", "Prep time", { min = 0, key_fact = true, half = true }),
        F.integer("cook_minutes", "Cook time", { min = 0, key_fact = true, half = true }),
        F.integer("rating", "Rating", { min = 1, max = 5, card = true, key_fact = true,
            description = "(Written 1 to 5.)", editor = "stars" }),
        F.uri("source_url", "Source"),
    },
})

carrier({
    key = "checklist", kind = "note", name = "Checklist", plural = "Checklists",
    emoji = "✅", family = "household", hub = false, shareable = true,
    description = "A list to tick off: packing, cleaning, moving, a routine.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.enum("purpose", "Purpose", {
            opt("packing", "Packing"), opt("cleaning", "Cleaning"), opt("moving", "Moving"),
            opt("routine", "Routine"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
    },
})

carrier({
    key = "shopping_list", kind = "note", name = "Shopping List", plural = "Shopping lists",
    emoji = "🛒", family = "household", hub = false, shareable = false,
    description = "What to buy. Anyone with a share link to a shared list can tick items.",
    section_config = { metaJson = false },
    form = { owner_state = "more", groups = { { "lists", "What is offered and what is at home" } } },
    fields = {
        F.string("store", "Store", { card = true, key_fact = true }),
        F.boolean("archived", "Put away", { description = "Hides the list on the Shopping page." }),
        F.string("often", "Often bought", { description = "The Shopping page offers these, the most usual first. (Written with semicolons.)", form_group = "lists", editor = "lines" }),
        F.string("at_home", "Usually at home", { description = "The Week page leaves these unticked among the ingredients. (Written with semicolons.)", form_group = "lists", editor = "lines" }),
        F.string("ready_made", "Dishes bought ready made", { description = "A planned dinner of this name is itself what has to be bought. (Written with semicolons.)", form_group = "lists", editor = "lines" }),
        F.string("needs_nothing", "Dinners that need nothing", { description = "A planned dinner of this name asks for no recipe and nothing to buy. (Written with semicolons.)", form_group = "lists", editor = "lines" }),
        F.string("often_once", "Bought once so far", { description = "The part of it that was bought a single time, which comes last there. Filled in by the hub.", by_hub = true }),
        F.string("shop_order", "Order in the shop", { description = "With semicolons, filled in by the hub: the order in which things were ticked. \"usual\" keeps the usual order of a shop.", by_hub = true }),
    },
})

carrier({
    key = "itinerary", kind = "note", name = "Itinerary", plural = "Itineraries",
    emoji = "🧭", family = "plans", hub = true, shareable = true,
    description = "A day-by-day plan for a trip. The dates are the note's own start and end.",
    section_config = { metaJson = false },
    form = { owner = "Trip", dates = true },
    fields = {
        F.string("destination", "Destination", { card = true, key_fact = true }),
    },
})

carrier({
    key = "house_manual", kind = "note", name = "House Manual", plural = "House manuals",
    emoji = "📘", family = "household", hub = false, shareable = true,
    description = "How things work at home: Wi-Fi, heating, appliances, waste, emergencies.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.enum("topic", "Topic", {
            opt("wifi", "Wi-Fi"), opt("heating", "Heating"), opt("appliances", "Appliances"),
            opt("waste", "Waste"), opt("emergency", "Emergency"), opt("guests", "Guests"),
            opt("other", "Other"),
        }, { card = true, key_fact = true }),
    },
})

carrier({
    key = "visit_log", kind = "note", name = "Visit Log", plural = "Visit logs",
    emoji = "🩺", family = "people", hub = true, shareable = false,
    description = "Notes from a visit to a doctor, school or authority. The visit date is the note's own start.",
    section_config = { metaJson = false },
    form = { owner = "Patient or student", dates = true },
    fields = {
        F.string("with", "With", { card = true, key_fact = true, description = "Doctor, teacher, caseworker.", half = true }),
        F.enum("kind", "Kind", {
            opt("doctor", "Doctor"), opt("dentist", "Dentist"), opt("school", "School"),
            opt("authority", "Authority"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.date("follow_up", "Follow-up", { card = true, key_fact = true,
            description = "The hub reminds you when this date comes up or has passed.", editor = "day" }),
        F.date("booked_for", "Appointment on", { description = "Booked already: the hub stops asking until that day." }),
        F.date("followed_up_on", "Followed up on", { key_fact = true }),
    },
})

carrier({
    key = "memory", kind = "note", name = "Memory", plural = "Memories",
    emoji = "💭", family = "people", hub = false, shareable = true,
    description = "Something worth remembering: a day, a saying, a milestone.",
    section_config = { metaJson = false },
    form = { owner = "Who it is about", others = "Who else, and its event" },
    fields = {
        F.date("date", "Date", { card = true, key_fact = true }),
        -- "Summer 2023", when nobody knows the day: "date" is then one in the middle of it.
        F.string("day_words", "About when"),
        F.string("place", "Place", { card = true, key_fact = true }),
    },
})

carrier({
    key = "gift_idea", kind = "note", name = "Gift Idea", plural = "Gift ideas",
    emoji = "🎁", family = "people", hub = false, shareable = false,
    description = "An idea for a present. The recipient is the owner.",
    section_config = { metaJson = false },
    form = { owner = "For whom" },
    fields = {
        F.enum("occasion", "Occasion", {
            opt("birthday", "Birthday"), opt("christmas", "Christmas"),
            opt("anniversary", "Anniversary"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("bought", "Bought", STATUS_COLORS.blue),
            opt("given", "Given", STATUS_COLORS.green),
        }, { card = true, key_fact = true, half = true }),
        F.money("price", "Price", { card = true, key_fact = true }),
        F.uri("url", "Link"),
    },
})

-- Resources --------------------------------------------------------------------

carrier({
    key = "id_document", kind = "resource", name = "ID Document", plural = "ID documents",
    emoji = "🪪", family = "admin", hub = true,
    description = "A passport, ID card, licence or permit. The holder is the owner.",
    section_config = { metaJson = false },
    form = { owner = "Holder" },
    fields = {
        F.enum("kind", "Kind", {
            opt("passport", "Passport"), opt("id_card", "ID card"),
            opt("driving_licence", "Driving licence"), opt("residence_permit", "Residence permit"),
            opt("health_card", "Health card"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.string("number", "Number", { sensitive = true, half = true }),
        F.date("expires_on", "Expires on", { card = true, key_fact = true }),
        F.date("booked_for", "Appointment on", { description = "Booked already: the hub stops asking until that day." }),
        F.string("issued_by", "Issued by"),
    },
})

carrier({
    key = "receipt", kind = "resource", name = "Receipt", plural = "Receipts",
    emoji = "🧾", family = "admin", hub = true,
    description = "Proof of purchase, with the warranty end where there is one.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.money("amount", "Amount", { card = true, key_fact = true, half = true }),
        F.string("store", "Store", { card = true, key_fact = true, half = true }),
        F.date("purchased_on", "Purchased on", { card = true, key_fact = true, half = true }),
        F.date("warranty_until", "Warranty until", { card = true, key_fact = true, half = true }),
    },
})

carrier({
    key = "contract_document", kind = "resource", name = "Contract Document", plural = "Contract documents",
    emoji = "📑", family = "admin", hub = false,
    description = "The signed paper behind a contract.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.string("provider", "Provider", { card = true, key_fact = true, half = true }),
        F.date("signed_on", "Signed on", { card = true, key_fact = true, half = true }),
    },
})

carrier({
    key = "medical_record", kind = "resource", name = "Medical Record", plural = "Medical records",
    emoji = "🏥", family = "people", hub = false,
    description = "A report, prescription, vaccination or lab result. Treat as private.",
    section_config = { metaJson = false },
    form = { owner = "Patient" },
    fields = {
        F.enum("kind", "Kind", {
            opt("report", "Report"), opt("prescription", "Prescription"),
            opt("vaccination", "Vaccination"), opt("lab_result", "Lab result"),
            opt("referral", "Referral"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.string("provider", "Provider", { card = true, key_fact = true, half = true }),
        F.date("date", "Date", { card = true, key_fact = true, half = true }),
        F.date("next_due", "Next due", { key_fact = true,
            description = "A booster, follow-up or refill.", half = true }),
    },
})

carrier({
    key = "manual", kind = "resource", name = "Manual", plural = "Manuals",
    emoji = "📖", family = "household", hub = false,
    description = "An appliance or product manual.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.string("product", "Product", { card = true, key_fact = true, half = true }),
        F.string("model", "Model", { card = true, key_fact = true, half = true }),
        F.string("serial_number", "Serial number", { sensitive = true }),
    },
})

carrier({
    key = "keepsake", kind = "resource", name = "Keepsake", plural = "Keepsakes",
    emoji = "🎨", family = "people", hub = false,
    description = "Artwork, a school report, a certificate.",
    section_config = { metaJson = false },
    form = { owner = "Belongs to" },
    fields = {
        F.enum("kind", "Kind", {
            opt("artwork", "Artwork"), opt("school_report", "School report"),
            opt("certificate", "Certificate"), opt("other", "Other"),
        }, { card = true, key_fact = true, half = true }),
        F.date("date", "Date", { card = true, key_fact = true, half = true }),
    },
})

carrier({
    key = "photo", kind = "resource", name = "Photo", plural = "Photos",
    emoji = "🖼️", family = "people", hub = false,
    description = "A family photo.",
    section_config = { metaJson = false },
    form = { owner = "Who is in it", others = "Who else is in it" },
    fields = {
        F.date("taken_on", "Taken on", { card = true, key_fact = true, half = true }),
        F.string("place", "Place", { card = true, key_fact = true, half = true }),
    },
})

-- Photos are categorized by content type only when the operator opts in: the
-- rule would also catch photographed receipts. Priority 1 keeps it behind any
-- rule the operator wrote.
FH.PHOTO_AUTO_DETECT = '{"contentTypes":["image/jpeg","image/heic","image/heif"],"priority":1}'

-- ---------------------------------------------------------------------------
-- Display format derivation and card fields
-- ---------------------------------------------------------------------------

local DERIVED_FORMAT = {
    date = "date", uri = "link", email = "email", enum = "pill",
    array_enum = "pills", boolean = "bool", number = "number", integer = "number",
}

local function derive(fields)
    for _, f in ipairs(fields) do
        if not f.format then
            f.format = (f.money and "currency") or DERIVED_FORMAT[f.type] or "text"
        end
        if f.fields then derive(f.fields) end
    end
end
for _, spec in ipairs(FH.carriers) do derive(spec.fields) end

-- Top-level fields of a carrier that are safe to show on cards.
function FH.carrier_card_fields(spec)
    local out = {}
    for _, f in ipairs(spec.fields) do
        if f.card and not f.sensitive then out[#out + 1] = f end
    end
    return out
end

-- Top-level fields the detail header's fact grid leads with.
function FH.carrier_key_facts(spec)
    local out = {}
    for _, f in ipairs(spec.fields) do
        if f.key_fact then out[#out + 1] = f end
    end
    return out
end

-- The field spec for a meta key, or nil.
function FH.carrier_field(spec, key)
    for _, f in ipairs(spec.fields) do
        if f.key == key then return f end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Relation types, tags and saved query definitions
-- ---------------------------------------------------------------------------

-- Relation types between group categories. `key` names the forward type in
-- cfg_taxonomy.relation_types; `back_key` names its reverse. A type whose
-- reverse has the same name is self-inverse ("partner of").
FH.RELATION_TYPES = {
    { key = "parent_of", name = "parent of", from = "person", to = "person", back_key = "child_of", back_name = "child of" },
    { key = "partner_of", name = "partner of", from = "person", to = "person", back_key = "partner_of", back_name = "partner of" },
    { key = "sibling_of", name = "sibling of", from = "person", to = "person", back_key = "sibling_of", back_name = "sibling of" },
    -- What the tie is in particular stands in the relation's own name (src/41-kin.lua).
    { key = "relative_of", name = "relative of", from = "person", to = "person", back_key = "relative_of", back_name = "relative of" },
    { key = "friend_of", name = "friend of", from = "person", to = "person", back_key = "friend_of", back_name = "friend of" },
    { key = "lives_in", name = "lives in", from = "person", to = "residence", back_key = "residents", back_name = "residents" },
    { key = "drives", name = "drives", from = "person", to = "vehicle", back_key = "driven_by", back_name = "driven by" },
    { key = "travels_on", name = "travels on", from = "person", to = "trip", back_key = "travelers", back_name = "travelers" },
    { key = "attends", name = "attends", from = "person", to = "institution", back_key = "attended_by", back_name = "attended by" },
    { key = "takes_part_in", name = "takes part in", from = "person", to = "event", back_key = "participants", back_name = "participants" },
    { key = "covers_residence", name = "covers", from = "contract", to = "residence", back_key = "covered_by_residence", back_name = "covered by" },
    { key = "covers_vehicle", name = "covers", from = "contract", to = "vehicle", back_key = "covered_by_vehicle", back_name = "covered by" },
    { key = "covers_person", name = "covers", from = "contract", to = "person", back_key = "covered_by_person", back_name = "covered by" },
    { key = "improves", name = "improves", from = "project", to = "residence", back_key = "improved_by", back_name = "improved by" },
}

-- Each tag has one defined use. `key` is the cfg_taxonomy.tags key.
FH.TAGS = {
    { key = "important", name = "important", description = "Pinned on the Family hub." },
    { key = "to_file", name = "to-file", description = "Needs filing; listed under Needs attention on the Family hub." },
    { key = "tax", name = "tax", description = "Relevant for the tax return." },
}
