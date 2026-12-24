-- Date math unit tests. Loads the built plugin.lua with a stub `mah` and checks
-- FH.dates against known calendar facts. Run from the repo root:
--   lua tests/lua/dates_test.lua
local H = dofile("tests/lua/harness.lua")
H.load_plugin()

local D = FH.dates
local eq = H.eq

-- days <-> civil ------------------------------------------------------------
eq(D.days("1970-01-01"), 0, "epoch is day 0")
eq(D.days("1970-01-02"), 1, "day after epoch")
eq(D.days("1969-12-31"), -1, "day before epoch")
eq(D.days("2000-03-01"), 11017, "2000-03-01")
eq(D.days("2026-12-20"), 20807, "2026-12-20")
for _, iso in ipairs({ "1900-02-28", "1900-03-01", "2000-02-29", "2024-02-29", "2026-12-31", "2027-01-01", "0400-02-29" }) do
  eq(D.iso(D.days(iso)), iso, "round trip " .. iso)
end

-- parsing ---------------------------------------------------------------------
eq(select("#", D.parse("2026-12-20")), 3, "parse returns three values")
local y, m, d = D.parse("2026-12-20T10:00")
eq(y, 2026, "datetime year")
eq(m, 12, "datetime month")
eq(d, 20, "datetime day")
eq(D.parse("2026-02-30"), nil, "Feb 30 is invalid")
eq(D.parse("2027-02-29"), nil, "Feb 29 in a common year is invalid")
eq(D.parse("2024-02-29") ~= nil, true, "Feb 29 in a leap year is valid")
eq(D.parse("2026-13-01"), nil, "month 13")
eq(D.parse("2026-00-10"), nil, "month 0")
eq(D.parse(""), nil, "empty string")
eq(D.parse(nil), nil, "nil")
eq(D.parse("soon"), nil, "text")
eq(D.parse(20261220), nil, "number")
eq(D.parse("2027-02-29", true) ~= nil, true, "lenient parse keeps Feb 29")

-- leap years --------------------------------------------------------------------
eq(D.is_leap(1900), false, "1900")
eq(D.is_leap(2000), true, "2000")
eq(D.is_leap(2024), true, "2024")
eq(D.is_leap(2026), false, "2026")
eq(D.days_in_month(2024, 2), 29, "Feb 2024")
eq(D.days_in_month(2026, 2), 28, "Feb 2026")
eq(D.days_in_month(2026, 12), 31, "Dec")
eq(D.days_in_month(2026, 4), 30, "Apr")

-- arithmetic --------------------------------------------------------------------
eq(D.add("2026-12-20", 12), "2027-01-01", "add across the year")
eq(D.add("2026-03-01", -1), "2026-02-28", "subtract into February")
eq(D.add("2024-03-01", -1), "2024-02-29", "subtract into a leap February")
eq(D.add("2026-12-20", 0), "2026-12-20", "add zero")
eq(D.diff("2026-12-20", "2027-01-01"), 12, "diff forward")
eq(D.diff("2027-01-01", "2026-12-20"), -12, "diff backward")
eq(D.diff("2026-12-20", "2026-12-20"), 0, "diff same day")
eq(D.diff("2026-12-20T23:59", "2026-12-21"), 1, "diff ignores time of day")
eq(D.diff("nope", "2026-12-21"), nil, "diff with a bad date")

-- weekdays ----------------------------------------------------------------------
eq(D.weekday("2026-12-20"), 0, "2026-12-20 is a Sunday")
eq(D.weekday("1970-01-01"), 4, "epoch was a Thursday")
eq(D.weekday("2026-12-25"), 5, "Christmas 2026 is a Friday")
eq(D.WEEKDAYS[D.weekday("2026-12-21") + 1], "monday", "weekday machine name")
eq(D.weekday_name("2026-12-24"), "thursday", "weekday_name")

-- age -----------------------------------------------------------------------------
eq(D.age_on("1990-05-15", "2026-05-14"), 35, "day before the birthday")
eq(D.age_on("1990-05-15", "2026-05-15"), 36, "on the birthday")
eq(D.age_on("1990-05-15", "2026-12-20"), 36, "after the birthday")
eq(D.age_on("2000-02-29", "2023-02-28"), 22, "Feb 29 person, Feb 28 of a common year")
eq(D.age_on("2000-02-29", "2023-03-01"), 23, "Feb 29 person counts on March 1 of a common year")
eq(D.age_on("2000-02-29", "2024-02-28"), 23, "Feb 29 person, Feb 28 of a leap year")
eq(D.age_on("2000-02-29", "2024-02-29"), 24, "Feb 29 person on Feb 29")
eq(D.age_on("2026-12-20", "2026-12-20"), 0, "born today")
eq(D.age_on("1904-05-15", "2026-12-20", true), nil, "year_unknown hides the age (no 122)")
eq(D.age_on("1904-02-29", "2026-12-20", true), nil, "year_unknown with Feb 29")
eq(D.age_on("2030-01-01", "2026-12-20"), nil, "a birth date in the future has no age")
eq(D.age_on("bad", "2026-12-20"), nil, "bad birthday")

-- next birthday ------------------------------------------------------------------
local nb, turning = D.next_birthday("1990-05-15", "2026-12-20")
eq(nb, "2027-05-15", "next birthday rolls into next year")
eq(turning, 37, "age turned")
nb, turning = D.next_birthday("1990-05-15", "2026-05-15")
eq(nb, "2026-05-15", "a birthday today is today")
eq(turning, 36, "turning on the day")
nb, turning = D.next_birthday("1990-12-31", "2026-12-31")
eq(nb, "2026-12-31", "birthday on the last day of the year")
eq(turning, 36, "turning on Dec 31")
nb = D.next_birthday("1990-01-01", "2026-12-31")
eq(nb, "2027-01-01", "birthday on New Year, the day after")
-- Feb 29 follows the host's age format: March 1 in common years.
nb, turning = D.next_birthday("2000-02-29", "2026-12-20")
eq(nb, "2027-03-01", "Feb 29 birthday lands on March 1 in a common year")
eq(turning, 27, "Feb 29 person turns 27 in 2027")
eq(D.next_birthday("2000-02-29", "2027-03-01"), "2027-03-01", "March 1 itself")
eq(D.next_birthday("2000-02-29", "2027-03-02"), "2028-02-29", "after the common-year stand-in, the real leap day")
eq(D.next_birthday("2000-02-29", "2028-02-29"), "2028-02-29", "leap day today")
eq(D.next_birthday("2000-02-29", "2028-03-01"), "2029-03-01", "after a leap day")
-- age_on and next_birthday agree: the day the age ticks over is the birthday.
for _, birth in ipairs({ "2000-02-29", "1990-05-15", "1988-12-31" }) do
  for _, today in ipairs({ "2026-01-01", "2027-03-01", "2028-02-29", "2026-12-20" }) do
    local n, t = D.next_birthday(birth, today)
    eq(D.age_on(birth, n), t, "age on the next birthday of " .. birth .. " from " .. today)
    eq(D.age_on(birth, D.add(n, -1)), t - 1, "age the day before it, " .. birth .. " from " .. today)
  end
end

-- year_unknown ---------------------------------------------------------------------
nb, turning = D.next_birthday("1904-02-29", "2026-12-20", true)
eq(nb, "2027-03-01", "year_unknown Feb 29 uses the same day math")
eq(turning, nil, "year_unknown has no age turned")
nb, turning = D.next_birthday("1850-07-04", "2026-07-05", true)
eq(nb, "2027-07-04", "year_unknown ignores the typed year")
eq(turning, nil, "no age whatever year was typed")
nb = D.next_birthday("1904-02-29", "2028-02-01", true)
eq(nb, "2028-02-29", "year_unknown Feb 29 in a leap year")
eq(D.next_birthday("not a date", "2026-12-20"), nil, "bad birthday has no next occurrence")

-- yearly events ----------------------------------------------------------------------
eq(D.next_occurrence("2019-06-01", "2026-12-20"), "2027-06-01", "yearly event next year")
eq(D.next_occurrence("2019-06-01", "2026-06-01"), "2026-06-01", "yearly event today")
eq(D.next_occurrence("2020-02-29", "2026-12-20"), "2027-03-01", "yearly Feb 29 event")
local _, years = D.next_occurrence("2019-06-01", "2026-12-20")
eq(years, 8, "years since the first occurrence")

-- countdown text and buckets -----------------------------------------------------------
eq(D.countdown("2026-12-20", "2027-01-01"), 12, "countdown")
eq(D.relative_text(0), "today", "today")
eq(D.relative_text(1), "tomorrow", "tomorrow")
eq(D.relative_text(12), "in 12 days", "in 12 days")
eq(D.relative_text(-1), "1 day overdue", "1 day overdue")
eq(D.relative_text(-3), "3 days overdue", "3 days overdue")
eq(D.bucket(-1), "overdue", "bucket overdue")
eq(D.bucket(0), "this_week", "bucket today")
eq(D.bucket(6), "this_week", "bucket day 6")
eq(D.bucket(7), "this_month", "bucket day 7")
eq(D.bucket(29), "this_month", "bucket day 29")
eq(D.bucket(30), "later", "bucket day 30")

-- repeats --------------------------------------------------------------------------------
eq(D.next_repeat("2026-12-01", "weekly", "2026-12-20"), "2026-12-22", "weekly keeps the weekday")
eq(D.next_repeat("2026-12-01", "weekly", "2026-12-22"), "2026-12-22", "an occurrence on the day itself counts")
eq(D.next_repeat("2026-12-01", "biweekly", "2026-12-20"), "2026-12-29", "every two weeks")
eq(D.next_repeat("2026-12-22", "weekdays", "2026-12-26"), "2026-12-28", "weekdays leave out the weekend")
eq(D.next_repeat("2026-12-22", "weekdays", "2026-12-23"), "2026-12-23", "and nothing else")
eq(D.next_repeat("2026-12-01", "three_weekly", "2026-12-02"), "2026-12-22", "every three weeks")
eq(D.next_repeat("2026-12-01", "other_day", "2026-12-20"), "2026-12-21", "every other day")
eq(D.next_repeat("2026-11-30", "quarterly", "2026-12-01"), "2027-02-28", "every three months, at the end of a short one")
eq(D.next_repeat("2026-11-30", "quarterly", "2027-03-01"), "2027-05-30", "and on the 30th again")
eq(D.next_repeat("2026-08-31", "half_yearly", "2026-12-20"), "2027-02-28", "every six months")
eq(D.next_repeat("2026-12-01", "daily", "2026-12-20"), "2026-12-20", "daily")
eq(D.next_repeat("2026-01-31", "monthly", "2026-02-01"), "2026-02-28", "monthly clamps to a short month")
eq(D.next_repeat("2026-01-31", "monthly", "2026-03-01"), "2026-03-31", "and does not drift afterwards")
eq(D.next_repeat("2026-01-31", "monthly", "2026-12-31"), "2026-12-31", "monthly on the last day of the year")
eq(D.next_repeat("2026-01-15", "monthly", "2026-12-20"), "2027-01-15", "monthly crosses the year")
eq(D.next_repeat("2024-05-04", "two_yearly", "2026-05-05"), "2028-05-04", "every two years")
eq(D.next_repeat("2024-02-29", "yearly", "2026-01-01"), "2026-03-01", "yearly follows the birthday rule")
eq(D.next_repeat("2026-12-24", "weekly", "2026-12-20"), "2026-12-24", "nothing happens before the first day")
eq(D.next_repeat("2026-12-19", nil, "2026-12-20"), nil, "a passed date that does not repeat has no next")
eq(D.next_repeat("2026-12-21", "", "2026-12-20"), "2026-12-21", "an empty frequency is a single date")
eq(D.next_repeat("junk", "weekly", "2026-12-20"), nil, "a bad date has no next")
eq(table.concat(D.occurrences("2026-12-01", "weekly", "2026-12-07", "2026-12-23"), " "), "2026-12-08 2026-12-15 2026-12-22", "occurrences in a window")
eq(#D.occurrences("2026-12-01", nil, "2026-12-02", "2026-12-23"), 0, "no occurrences after a single date")
eq(#D.occurrences("2000-01-01", "daily", "2026-01-01", "2030-01-01"), 400, "occurrences are capped")
eq(D.week_start("2026-12-20"), "2026-12-14", "Sunday belongs to the week of the Monday before")
eq(D.week_start("2026-12-21"), "2026-12-21", "Monday starts a week")

-- windows --------------------------------------------------------------------------------
local from, to = D.window("2026-12-20", 60)
eq(from, "2026-12-20", "window from")
eq(to, "2027-02-18", "window to is exclusive")
from, to = D.window("2026-12-20", 60, 30)
eq(from, "2026-11-20", "window reaches back")
eq(to, "2027-02-18", "window to with a back reach")
eq(D.month_start("2026-12-20"), "2026-12-01", "month start")
eq(D.month_end_exclusive("2026-12-20"), "2027-01-01", "month end is exclusive and crosses the year")
eq(D.month_end_exclusive("2024-02-10"), "2024-03-01", "February in a leap year")
eq(D.ym("2026-12-20"), "2026-12", "year-month")
eq(D.shift_month("2026-12", 1), "2027-01", "next month")
eq(D.shift_month("2026-01", -1), "2025-12", "previous month")
eq(D.shift_month("2026-05", 0), "2026-05", "same month")
eq(D.parse_ym("2026-12"), "2026-12-01", "parse_ym")
eq(D.parse_ym("2026-13"), nil, "parse_ym rejects month 13")
eq(D.parse_ym("junk"), nil, "parse_ym rejects junk")
eq(D.parse_ym("1900-01"), "1900-01-01", "parse_ym accepts the first supported year")
eq(D.parse_ym("9998-12"), "9998-12-01", "parse_ym accepts the last supported year")
eq(D.parse_ym("1899-12"), nil, "parse_ym rejects a year before 1900")
eq(D.parse_ym("9999-01"), nil, "parse_ym rejects 9999, whose month end is year 10000")
eq(D.parse_ym("0000-06"), nil, "parse_ym rejects year 0")

-- query literals are quoted ISO strings, so injection by a date is impossible
eq(D.lit("2026-12-20"), '"2026-12-20"', "literal")
eq(D.lit("2026-12-20T10:00"), '"2026-12-20"', "literal drops the time")
eq(D.lit('2026-12-20" OR 1=1'), nil, "literal refuses non-dates")


do -- a weekday of the month
  local function next_one(start, freq, after) return FH.dates.next_repeat(start, freq, after) end
  eq(next_one("2027-01-04", "month_weekday", "2027-01-05"), "2027-02-01", "the first Monday")
  eq(next_one("2026-12-22", "month_weekday", "2026-12-23"), "2027-01-26", "the fourth Tuesday")
  eq(next_one("2027-01-29", "month_weekday", "2027-01-30"), "2027-02-26", "a fifth Friday is the last where there is none")
  eq(next_one("2026-12-25", "month_last", "2026-12-26"), "2027-01-29", "the last Friday")
end
H.finish()
