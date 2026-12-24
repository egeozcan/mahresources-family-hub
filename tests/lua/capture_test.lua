-- Unit tests for quick capture: what one typed line turns into.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local eq, truthy = H.eq, H.truthy

-- 2026-12-22 is a Tuesday.
local PEOPLE = { { id = 1, name = "Mira Example" }, { id = 2, name = "Jonas Example" }, { id = 3, name = "Theo Example" }, { id = 4, name = "Lena Example" } }
local function show(text)
  local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] })
  return table.concat({ r.kind, r.title, r.date or "-", r.time or "-", r.repeats or "-", r.person_name and r.person_name:match("^%S+") or "-" }, " | ")
end

for _, c in ipairs({
  -- the lines of the persona
  { "dentist called, Theo 14 January 15:30", "event | dentist called, Theo | 2027-01-14 | 15:30 | - | Theo" },
  { "sign the school form by Friday (Jonas)", "todo | sign the school form | 2026-12-25 | - | - | Jonas" },
  { "Theo said the moon follows us because it is lonely", "memory | Theo said the moon follows us because it is lonely | 2026-12-22 | - | - | Theo" },
  -- who
  { "Jonas: book the car service", "todo | book the car service | - | - | - | Jonas" },
  { "Jonas has to renew the parking permit tomorrow", "todo | renew the parking permit | 2026-12-23 | - | - | Jonas" },
  { "@lena pack the climbing bag today", "todo | pack the climbing bag | 2026-12-22 | - | - | Lena" },
  { "call Theo's teacher", "todo | call Theo's teacher | - | - | - | -" },
  -- when
  { "water the plants every week", "todo | water the plants | 2026-12-22 | - | weekly | -" },
  { "change bedding every 2 weeks", "todo | change bedding | 2026-12-22 | - | biweekly | -" },
  { "Lena climbing every Tuesday 17:00", "event | Lena climbing | 2026-12-22 | 17:00 | weekly | Lena" },
  { "bins every other Thursday", "todo | bins | 2026-12-24 | - | biweekly | -" },
  { "pay the kindergarten fee monthly", "todo | pay the kindergarten fee | 2026-12-22 | - | monthly | -" },
  { "parents evening 12.1. at 7pm", "event | parents evening | 2027-01-12 | 19:00 | - | -" },
  { "return library books in 2 weeks", "todo | return library books | 2027-01-05 | - | - | -" },
  { "book the ferry before 1 March", "todo | book the ferry | 2027-02-28 | - | - | -" },
  { "visit Helga next Friday", "event | visit Helga | 2027-01-01 | - | - | -" },
  { "swimming at 9", "event | swimming | 2026-12-22 | 09:00 | - | -" },
  { "tax papers 31/7/2027", "todo | tax papers | 2027-07-31 | - | - | -" },
  { "school play January 20th 2027 5:30 pm", "event | school play | 2027-01-20 | 17:30 | - | -" },
  { "renew passport 2027-02-03", "todo | renew passport | 2027-02-03 | - | - | -" },
  { "party at 12am", "event | party | 2026-12-22 | 00:00 | - | -" },
  -- the lines a reviewer lost trust over
  { "Lena climbing competition Sat 10:00", "event | Lena climbing competition | 2026-12-26 | 10:00 | - | Lena" },
  { "dentist Mon 15:30", "event | dentist | 2026-12-28 | 15:30 | - | -" },
  { "piano concert Sun", "event | piano concert | 2026-12-27 | - | - | -" },
  { "dentist fri 9.30", "event | dentist | 2026-12-25 | 09:30 | - | -" },
  { "dentist 14.1. at 9.30", "event | dentist | 2027-01-14 | 09:30 | - | -" },
  { "swim every Monday until 1 March", "todo | swim | 2026-12-28 | - | weekly | -" },
  { "pay rent on the 1st of every month", "todo | pay rent | 2027-01-01 | - | monthly | -" },
  { "pay rent every month on the 1st", "todo | pay rent | 2027-01-01 | - | monthly | -" },
  { "swimming every Tuesday and Thursday 16:00", "event | swimming | 2026-12-22 | 16:00 | weekly | -" },
  { "buy a present for Helga by Thursday", "todo | buy a present for Helga | 2026-12-24 | - | - | -" },
  { "holiday 20 July to 27 July", "event | holiday | 2027-07-20 | - | - | -" },
  { "robot every other day", "todo | robot | 2026-12-22 | - | other_day | -" },
  { "change filter every 3 months", "todo | change filter | 2026-12-22 | - | quarterly | -" },
  { "Jonas pick up Theo tomorrow", "todo | pick up Theo | 2026-12-23 | - | - | Jonas" },
  { "remind Jonas to call the plumber", "todo | call the plumber | - | - | - | Jonas" },
  { "Lena's bike needs air", "todo | Lena's bike needs air | - | - | - | -" },
  { "need milk", "shopping | milk | - | - | - | -" },
  { "we need to talk about summer", "todo | talk about summer | - | - | - | -" },
  { "ice cream to the shopping list", "shopping | ice cream | - | - | - | -" },
  { "Put ice cream on the list.", "shopping | ice cream | - | - | - | -" },
  { "add milk and eggs to our shopping list", "shopping | milk, eggs | - | - | - | -" },
  { "print the shopping list", "todo | print the shopping list | - | - | - | -" },
  { "tell Jonas to look at the shopping list", "todo | tell Jonas to look at the shopping list | - | - | - | -" },
  { "put the bins out on Friday", "todo | put the bins out | 2026-12-25 | - | - | -" },
  { "Theo dentist Friday 15:30 with Mira", "event | Theo dentist | 2026-12-25 | 15:30 | - | Theo" },
  -- rhythms put into other words (src/51-rounds.lua)
  { "cinema with Jonas on the last Friday of every month 20:00", "event | cinema with Jonas | 2026-12-25 | 20:00 | month_last | Jonas" },
  { "clean the bathroom weekly, me and Jonas alternate", "todo | clean the bathroom | 2026-12-22 | - | weekly | Mira" },
  { "clean the bathroom weekly, Jonas and me alternate.", "todo | clean the bathroom | 2026-12-22 | - | weekly | Jonas" },
  { "pay rent first of the month", "todo | pay rent | 2027-01-01 | - | monthly | -" },
  { "pay rent on the 1st of each month", "todo | pay rent | 2027-01-01 | - | monthly | -" },
  { "dentist on the first of the month 10:00", "event | dentist on the first of the month | 2026-12-22 | 10:00 | - | -" },
  { "Theo and me went to the cinema on the last Friday of every month", "memory | Theo and me went to the cinema on the last Friday of every month | 2026-12-18 | - | - | Theo" },
  -- days and times as they are typed in a hurry
  { "dentist lena 25.12 15:30", "event | dentist lena | 2026-12-25 | 15:30 | - | Lena" },
  { "piano lena mondays 17:00", "event | piano lena | 2026-12-28 | 17:00 | weekly | Lena" },
  { "football theo on tuesdays and thursdays 16:00", "event | football theo | 2026-12-22 | 16:00 | weekly | Theo" },
  { "dentist 31 feb 10:00", "todo | dentist 31 feb 10:00 | - | - | - | -" },
  { "Lena home from school at 1 today", "event | Lena home from school | 2026-12-22 | 13:00 | - | Lena" },
  { "dentist at 3:30 friday", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "flight friday 03:30", "event | flight | 2026-12-25 | 03:30 | - | -" },
  { "flight friday 5 am", "event | flight | 2026-12-25 | 05:00 | - | -" },
  { "football Theo sat 10-11:30", "event | football Theo | 2026-12-26 | 10:00 | - | Theo" },
  { "meeting 9-11 tomorrow", "event | meeting | 2026-12-23 | 09:00 | - | -" },
  { "meeting tomorrow from 4 to 5", "event | meeting | 2026-12-23 | 16:00 | - | -" },
  { "read pages 9-11 tomorrow", "todo | read pages 9-11 | 2026-12-23 | - | - | -" },
  -- a name behind the day
  { "hoover saturday Jonas", "todo | hoover | 2026-12-26 | - | - | Jonas" },
  { "empty dishwasher every day Lena", "todo | empty dishwasher | 2026-12-22 | - | daily | Lena" },
  { "return library books by friday Lena", "todo | return library books | 2026-12-25 | - | - | Lena" },
  { "tomorrow call Jonas", "todo | call Jonas | 2026-12-23 | - | - | -" },
  { "call school friday morning Jonas", "todo | call school (morning) | 2026-12-25 | - | - | Jonas" },
  { "bins out every wednesday evening Jonas", "todo | bins out (evening) | 2026-12-23 | - | weekly | Jonas" },
  { "feed the cat every morning", "todo | feed the cat (morning) | 2026-12-22 | - | daily | -" },
  { "laundry Jonas", "todo | laundry | - | - | - | Jonas" },
  { "call Jonas", "todo | call Jonas | - | - | - | -" },
  { "birthday present Jonas", "todo | birthday present Jonas | - | - | - | -" },
  -- several days
  { "Jonas nights Mon to Wed", "event | Jonas nights | 2026-12-28 | - | - | Jonas" },
  { "Jonas nights Tue to Thu", "event | Jonas nights | 2026-12-29 | - | - | Jonas" },
  { "Jonas late shift Mon-Wed 13:30", "event | Jonas late shift | 2026-12-28 | 13:30 | - | Jonas" },
  { "Jonas late shift Mon, Tue and Thu 13:30", "event | Jonas late shift | 2026-12-28 | 13:30 | - | Jonas" },
  { "Jonas pay the rent on the 1st", "todo | pay the rent | 2027-01-01 | - | - | Jonas" },
  { "fix the lamp on the 2nd floor", "todo | fix the lamp on the 2nd floor | - | - | - | -" },
  { "dentist on the 24th of January 10:00", "event | dentist | 2027-01-24 | 10:00 | - | -" },
  { "dentist tomorrow at half past 3", "event | dentist | 2026-12-23 | 15:30 | - | -" },
  { "dentist tomorrow quarter to 9", "event | dentist | 2026-12-23 | 08:45 | - | -" },
  { "dentist yesterday 15:30", "event | dentist | 2026-12-21 | 15:30 | - | -" },
  { "Jonas and Lena climbing saturday 10:00", "event | Jonas and Lena climbing | 2026-12-26 | 10:00 | - | Jonas" },
  -- early, late and over midnight
  { "Jonas early shift 6:00 Friday", "event | Jonas early shift | 2026-12-25 | 06:00 | - | Jonas" },
  { "Jonas early shift 6:00-14:00 Friday", "event | Jonas early shift | 2026-12-25 | 06:00 | - | Jonas" },
  { "Jonas early 6:30-14:30 Mon", "event | Jonas early | 2026-12-28 | 06:30 | - | Jonas" },
  { "Jonas early 6-2 Friday", "event | Jonas early | 2026-12-25 | 06:00 | - | Jonas" },
  { "Jonas night shift Mon 21:00-6:00", "event | Jonas night shift | 2026-12-28 | 21:00 | - | Jonas" },
  { "train Friday 5:30", "event | train | 2026-12-25 | 05:30 | - | -" },
  { "dentist Friday 3:30", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "party Friday at 6", "event | party | 2026-12-25 | 18:00 | - | -" },
  { "party Friday 6-7:30pm", "event | party | 2026-12-25 | 18:00 | - | -" },
  { "yoga Wed 18:30 - 19:45", "event | yoga | 2026-12-23 | 18:30 | - | Mira" },
  { "yoga Wed 18:30 – 19:45", "event | yoga | 2026-12-23 | 18:30 | - | Mira" },
  { "yoga Wed 18:30 to 19:45", "event | yoga | 2026-12-23 | 18:30 | - | Mira" },
  { "yoga Wed from 18:30 until 19:45", "event | yoga | 2026-12-23 | 18:30 | - | Mira" },
  { "doctor 16.30 Thursday", "event | doctor | 2026-12-24 | 16:30 | - | -" },
  { "pay 16.30 Thursday", "todo | pay 16.30 | 2026-12-24 | - | - | -" },
  -- the weekdays of a month
  { "bins every 2nd Wednesday", "todo | bins | 2026-12-23 | - | biweekly | -" },
  { "cellar every last Friday", "todo | cellar | 2026-12-25 | - | month_last | -" },
  { "bins first Monday of the month", "todo | bins | 2027-01-04 | - | month_weekday | -" },
  { "bins on the first Monday of every month", "todo | bins | 2027-01-04 | - | month_weekday | -" },
  { "choir every third Thursday 19:00", "event | choir | 2026-12-24 | 19:00 | three_weekly | -" },
  -- herself
  { "remind me to call the bank tomorrow", "todo | call the bank | 2026-12-23 | - | - | Mira" },
  { "I have to call the bank tomorrow", "todo | call the bank | 2026-12-23 | - | - | Mira" },
  { "me: call the bank", "todo | call the bank | - | - | - | Mira" },
  -- a job at a time
  { "call dentist tomorrow 9:00", "todo | call dentist | 2026-12-23 | 09:00 | - | -" },
  { "Jonas pick up Theo 15:00", "event | Jonas pick up Theo | 2026-12-22 | 15:00 | - | Theo" },
  { "Jonas pick up the parcel 15:00", "todo | pick up the parcel | 2026-12-22 | 15:00 | - | Jonas" },
  { "bring Theo a jumper 15:00", "todo | bring Theo a jumper | 2026-12-22 | 15:00 | - | -" },
  { "Theo to Lena wednesday", "event | Theo to Lena | 2026-12-23 | - | - | Theo" },
  { "Theo to feed the cat wednesday", "todo | feed the cat | 2026-12-23 | - | - | Theo" },
  { "Theo pickup 15:00 Lena", "event | Theo pickup | 2026-12-22 | 15:00 | - | Theo" },
  -- dinner without the word
  { "pizza tonight", "dinner | pizza | 2026-12-22 | - | - | -" },
  { "tacos on thursday", "dinner | tacos | 2026-12-24 | - | - | -" },
  { "Spaghetti Bolognese friday", "dinner | Spaghetti Bolognese | 2026-12-25 | - | - | -" },
  { "order pizza tonight", "todo | order pizza | 2026-12-22 | - | - | -" },
  { "pizza party friday", "event | pizza party | 2026-12-25 | - | - | -" },
  { "pizza dough by friday", "todo | pizza dough | 2026-12-25 | - | - | -" },
  -- shopping without the word
  { "no milk left", "shopping | milk | - | - | - | -" },
  { "we're running low on dishwasher tablets", "shopping | dishwasher tablets | - | - | - | -" },
  { "Toothpaste", "shopping | Toothpaste | - | - | - | -" },
  { "no school on Friday", "event | no school | 2026-12-25 | - | - | -" },
  -- days written twice, hours written otherwise, and what used to stay in the name
  { "Fri 25 Dec to Sun 27 Dec Grandma visits", "event | Grandma visits | 2026-12-25 | - | - | -" },
  { "night shift Fri 25 Dec to Sun 27 Dec", "event | night shift | 2026-12-25 | - | - | -" },
  { "dentist Friday 25 Dec 15:30", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "dentist fri 3.30pm", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "dentist friday 1530", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "dentist friday 15h", "event | dentist | 2026-12-25 | 15:00 | - | -" },
  { "dentist friday 15h30", "event | dentist | 2026-12-25 | 15:30 | - | -" },
  { "party 5 January 2027", "event | party | 2027-01-05 | - | - | -" },
  { "change water filter every 3 months starting 1 Feb", "todo | change water filter | 2027-02-01 | - | quarterly | -" },
  { "swimming every Wed 16:00 for 10 weeks", "event | swimming | 2026-12-23 | 16:00 | weekly | -" },
  { "remind me Friday to call the insurance", "todo | call the insurance | 2026-12-25 | - | - | Mira" },
  { "remind me on Friday at 9 to call the insurance", "todo | call the insurance | 2026-12-25 | 09:00 | - | Mira" },
  { "Lena sleepover at Emma's Saturday 18:00 to Sunday 10:00", "event | Lena sleepover at Emma's | 2026-12-26 | 18:00 | - | Lena" },
  { "Jonas off Friday", "event | Jonas off | 2026-12-25 | - | - | Jonas" },
  { "Theo no school Friday", "event | Theo no school | 2026-12-25 | - | - | Theo" },
  -- days and hours that were dropped without a word
  { "renew passport in March", "todo | renew passport | 2027-03-31 | - | - | -" },
  { "book flights in march 2028", "todo | book flights | 2028-03-01 | - | - | -" },
  { "wrap the presents in December", "todo | wrap the presents | 2026-12-22 | - | - | -" },
  { "drive Lena to the eye clinic thursday 10", "event | drive Lena to the eye clinic | 2026-12-24 | 10:00 | - | Lena" },
  { "meeting friday 10 to 11", "event | meeting | 2026-12-25 | 10:00 | - | -" },
  { "dentist Theo Friday half past three", "event | dentist Theo | 2026-12-25 | 15:30 | - | Theo" },
  { "swimming mon 17:00 until march", "event | swimming | 2026-12-28 | 17:00 | weekly | -" },
  { "swimming mon 17:00 until 1 march", "event | swimming | 2026-12-28 | 17:00 | weekly | -" },
  { "holiday monday until 5 January", "event | holiday | 2026-12-28 | - | - | -" },
  { "bake cake friday 12 muffins", "todo | bake cake 12 muffins | 2026-12-25 | - | - | -" },
  { "book babysitter for 9 Jan", "todo | book babysitter for 9 Jan | - | - | - | -" },
  { "order cake for saturday", "todo | order cake for saturday | - | - | - | -" },
  { "swimming for Friday", "todo | swimming | 2026-12-25 | - | - | -" },
  { "water the plants every 3 days", "todo | water the plants | 2026-12-22 | - | third_day | -" },
  { "Lena: school lunch every weekday except Wednesday", "event | school lunch | 2026-12-22 | - | weekly | Lena" },
  { "Sunday pasta with tomato sauce", "dinner | pasta with tomato sauce | 2026-12-27 | - | - | -" },
  { "pasta with Lena Sunday", "todo | pasta with Lena | 2026-12-27 | - | - | -" },
  { "judo every day except weekends", "event | judo | 2026-12-22 | - | weekdays | -" },
  { "car inspection every 2 years from 20 January", "todo | car inspection | 2027-01-20 | - | two_yearly | -" },
  { "renew the passports every other year", "todo | renew the passports | 2026-12-22 | - | two_yearly | -" },
  { "service the boiler every half year", "todo | service the boiler | 2026-12-22 | - | half_yearly | -" },
  { "water the cactus every 10 days", "todo | water the cactus | 2026-12-22 | - | ten_day | -" },
  { "Jonas collect parcel", "todo | collect parcel | - | - | - | Jonas" },
  -- a chore that is running already
  { "feed Oskar every day from 18.12. Theo", "todo | feed Oskar | 2026-12-22 | - | daily | Theo" },
  { "bins every week from 18.12.", "todo | bins | 2026-12-25 | - | weekly | -" },
  { "swim every week from 18.12.2027", "todo | swim | 2027-12-18 | - | weekly | -" },
  { "renew passport 18.12.", "todo | renew passport | 2027-12-18 | - | - | -" },
  { "book club thursday 19:00", "event | book club | 2026-12-24 | 19:00 | - | -" },
  -- rhythms
  { "water plants every 3 weeks", "todo | water plants | 2026-12-22 | - | three_weekly | -" },
  { "pack lunch every weekday", "todo | pack lunch | 2026-12-22 | - | weekdays | -" },
  { "clean bathroom every weekend", "todo | clean bathroom | 2026-12-26 | - | weekly | -" },
  { "piano every monday 17:00 until june", "event | piano | 2026-12-28 | 17:00 | weekly | -" },
  -- things to buy
  { "milk, bread, 2 kg flour", "shopping | milk, bread, 2 kg flour | - | - | - | -" },
  { "get milk and dishwasher salt", "shopping | milk, dishwasher salt | - | - | - | -" },
  { "Get some oat milk", "shopping | some oat milk | - | - | - | -" },
  { "get 2 kg flour, bin bags and a cake", "shopping | 2 kg flour, bin bags, a cake | - | - | - | -" },
  { "get Theo from school", "todo | get Theo from school | - | - | - | -" },
  { "get a haircut", "todo | get a haircut | - | - | - | -" },
  { "get the car washed", "todo | get the car washed | - | - | - | -" },
  { "get milk and call the plumber", "shopping | milk | - | - | - | -" },
  { "get bread tomorrow", "shopping | bread for Wednesday | - | - | - | -" },
  { "get a cake for Theo's party", "todo | get a cake for Theo's party | - | - | - | -" },
  { "get the paper from the car", "todo | get the paper from the car | - | - | - | -" },
  { "call Helga, pack", "todo | call Helga, pack | - | - | - | -" },
  { "buy milk and call the plumber", "shopping | milk | - | - | - | -" },
  -- what is cooked
  { "dinner Thursday: lasagne", "dinner | lasagne | 2026-12-24 | - | - | -" },
  { "Dinner tomorrow pancakes", "dinner | pancakes | 2026-12-23 | - | - | -" },
  { "dinner on 5 January fish and chips", "dinner | fish and chips | 2027-01-05 | - | - | -" },
  { "dinner Thursday: lentil soup with salad", "dinner | lentil soup with salad | 2026-12-24 | - | - | -" },
  { "pasta with pesto for dinner Friday", "dinner | pasta with pesto | 2026-12-25 | - | - | -" },
  { "lasagne for dinner Friday", "dinner | lasagne | 2026-12-25 | - | - | -" },
  { "make pizza for dinner", "dinner | pizza | 2026-12-22 | - | - | -" },
  { "dinner: leftovers", "dinner | leftovers | 2026-12-22 | - | - | -" },
  { "Friday dinner raclette", "dinner | raclette | 2026-12-25 | - | - | -" },
  { "Friday dinner: raclette", "dinner | raclette | 2026-12-25 | - | - | -" },
  { "Fri dinner tacos", "dinner | tacos | 2026-12-25 | - | - | -" },
  { "on Friday dinner: fish and chips", "dinner | fish and chips | 2026-12-25 | - | - | -" },
  { "Tonight dinner: pizza", "dinner | pizza | 2026-12-22 | - | - | -" },
  { "tomorrow dinner: tacos", "dinner | tacos | 2026-12-23 | - | - | -" },
  { "5 January dinner lentil soup with salad", "dinner | lentil soup with salad | 2027-01-05 | - | - | -" },
  { "Friday dinner with Jonas", "event | dinner with Jonas | 2026-12-25 | - | - | Jonas" },
  { "Friday dinner Jonas", "event | dinner Jonas | 2026-12-25 | - | - | Jonas" },
  { "Friday dinner raclette 19:00", "event | dinner raclette | 2026-12-25 | 19:00 | - | -" },
  { "Friday 19:00 dinner raclette", "event | dinner raclette | 2026-12-25 | 19:00 | - | -" },
  { "dinner thursday with Jonas 19:00", "event | dinner with Jonas | 2026-12-24 | 19:00 | - | Jonas" },
  { "Friday dinner at Luigi's", "event | dinner at Luigi's | 2026-12-25 | - | - | -" },
  { "Friday dinner", "event | dinner | 2026-12-25 | - | - | -" },
  { "Friday lunch raclette", "event | lunch raclette | 2026-12-25 | - | - | -" },
  { "dinner Friday at Luigi's", "event | dinner at Luigi's | 2026-12-25 | - | - | -" },
  { "dinner Friday 19:00", "event | dinner | 2026-12-25 | 19:00 | - | -" },
  { "invite Helga for dinner Friday", "todo | invite Helga for dinner | 2026-12-25 | - | - | -" },
  { "thaw the chicken for dinner tomorrow", "todo | thaw the chicken for dinner | 2026-12-23 | - | - | -" },
  { "dinner ideas", "todo | dinner ideas | - | - | - | -" },
  { "dinner with Jonas tomorrow", "event | dinner with Jonas | 2026-12-23 | - | - | Jonas" },
  -- words that only look like dates stay in the title
  { "change filter 9.30", "todo | change filter 9.30 | - | - | - | -" },
  { "the cat sat in the sun", "todo | the cat sat in the sun | - | - | - | -" },
  { "buy a 14.1 inch laptop bag", "shopping | a 14.1 inch laptop bag | - | - | - | -" },
  { "return 3 books", "todo | return 3 books | - | - | - | -" },
  { "ask about 32.13.", "todo | ask about 32.13. | - | - | - | -" },
  { "tomorrow", "todo | tomorrow | - | - | - | -" },
  { "meet at 25:00", "todo | meet at 25:00 | - | - | - | -" },
  -- the other kinds
  { "gift for Lena: chalk bag", "gift_idea | chalk bag | - | - | - | Lena" },
  { "gift idea climbing gym pass", "gift_idea | climbing gym pass | - | - | - | -" },
  { "memory: first snow with Theo at 14:00", "memory | first snow with Theo at 14:00 | 2026-12-22 | - | - | Theo" },
  -- what has been is a memory, with all of its words
  { "Lena swam 25 metres yesterday", "memory | Lena swam 25 metres yesterday | 2026-12-21 | - | - | Lena" },
  { "Theo rode without stabilisers on Sunday", "memory | Theo rode without stabilisers on Sunday | 2026-12-20 | - | - | Theo" },
  { "we got lost in the fog last weekend", "memory | we got lost in the fog last weekend | 2026-12-19 | - | - | -" },
  { "the cat ate the soup last night", "memory | the cat ate the soup last night | 2026-12-21 | - | - | -" },
  { "Theo and Lena built a raft on 12 August", "memory | Theo and Lena built a raft on 12 August | 2026-08-12 | - | - | Theo" },
  { "Theo said on Friday that the moon is lonely", "memory | Theo said on Friday that the moon is lonely | 2026-12-18 | - | - | Theo" },
  { "remember when Theo fell asleep in the soup", "memory | Theo fell asleep in the soup | 2026-12-22 | - | - | Theo" },
  { "Remember that Lena swam yesterday", "memory | Lena swam yesterday | 2026-12-21 | - | - | Lena" },
  { "memory: remember the lake yesterday", "memory | the lake yesterday | 2026-12-21 | - | - | -" },
  -- what somebody asks or says, a sentence in quotation marks, and a picture
  { "Theo: why is the moon following us", "memory | Theo: why is the moon following us | 2026-12-22 | - | - | Theo" },
  { "Theo: can fish sleep?", "memory | Theo: can fish sleep? | 2026-12-22 | - | - | Theo" },
  { 'Theo: "tomorrow I am seven"', 'memory | Theo: "tomorrow I am seven" | 2026-12-22 | - | - | Theo' },
  { "“The soup is asleep”", "memory | “The soup is asleep” | 2026-12-22 | - | - | -" },
  { "Lena: why is the bus always late on Friday?", "memory | Lena: why is the bus always late on Friday? | 2026-12-22 | - | - | Lena" },
  { "photo of Theo with his snowman", "memory | photo of Theo with his snowman | 2026-12-22 | - | - | Theo" },
  { "photos of the lake, the boat and the tent", "memory | photos of the lake, the boat and the tent | 2026-12-22 | - | - | -" },
  -- but a job stays a job
  { "Jonas: buy cat litter", "todo | buy cat litter | - | - | - | Jonas" },
  { "Jonas: can you buy milk?", "todo | can you buy milk? | - | - | - | Jonas" },
  { "Jonas: who picks up Theo on Friday?", "todo | who picks up Theo | 2026-12-25 | - | - | Jonas" },
  { "Lena: what to pack for the trip", "todo | what to pack for the trip | - | - | - | Lena" },
  { "Theo: the moon is following us because it is lonely", "memory | Theo: the moon is following us because it is lonely | 2026-12-22 | - | - | Theo" },
  { "Theo: I want to marry the cat", "memory | Theo: I want to marry the cat | 2026-12-22 | - | - | Theo" },
  { "Theo: it's raining upwards", "memory | Theo: it's raining upwards | 2026-12-22 | - | - | Theo" },
  { "Jonas: the bins", "todo | the bins | - | - | - | Jonas" },
  { "Theo: gym bag", "todo | gym bag | - | - | - | Theo" },
  { "Jonas: fix the lamp", "todo | fix the lamp | - | - | - | Jonas" },
  { "Jonas: fix the lamp because it is dark", "todo | fix the lamp because it is dark | - | - | - | Jonas" },
  { "Lena: homework is due", "todo | homework is due | - | - | - | Lena" },
  { "Jonas: the dishwasher is broken", "todo | the dishwasher is broken | - | - | - | Jonas" },
  { "Jonas: Theo has football", "todo | Theo has football | - | - | - | Jonas" },
  { "Jonas: don't forget the milk", "todo | don't forget the milk | - | - | - | Jonas" },
  { "Theo: homework", "todo | homework | - | - | - | Theo" },
  { "Sort the cellar", "todo | Sort the cellar | - | - | - | -" },
  { 'return "The Gruffalo" to the library', 'todo | return "The Gruffalo" to the library | - | - | - | -' },
  { '"Wicked" tickets', 'todo | "Wicked" tickets | - | - | - | -' },
  { "photo of Lena for the passport", "todo | photo of Lena for the passport | - | - | - | -" },
  { "photo of Lena by Friday", "todo | photo of Lena | 2026-12-25 | - | - | -" },
  -- and what is still to come, or only speaks of it, is not
  { "remember to call Helga on Sunday", "todo | call Helga | 2026-12-27 | - | - | -" },
  { "Theo dentist Friday", "event | Theo dentist | 2026-12-25 | - | - | Theo" },
  { "Theo invited to a party on Saturday", "event | Theo invited to a party | 2026-12-26 | - | - | Theo" },
  { "we need a babysitter on Friday", "todo | need a babysitter | 2026-12-25 | - | - | -" },
  { "ask Theo's teacher about yesterday", "todo | ask Theo's teacher about yesterday | - | - | - | -" },
  { "finish the soup from yesterday", "todo | finish the soup from yesterday | - | - | - | -" },
  { "Jonas: pay what was due yesterday", "todo | pay what was due yesterday | - | - | - | Jonas" },
}) do
  eq(show(c[1]), c[2], "capture: " .. c[1])
end

-- A to-do that nothing in the line speaks for is offered as a memory.
for text, want in pairs({
  ["Theo has a new best friend"] = true, ["Jonas works from home"] = true,
  ["Sort the cellar"] = false, ["Jonas: the tap in the bathroom drips"] = false, ["Lena's bike needs air"] = false, ["take the bins out"] = false,
  ["new school shoes for Theo"] = false, ["Jonas pick up the parcel"] = false, ["cellar key"] = false, ["Mum: call the bank"] = false,
  ["to-do: the moon is following us"] = false, ["the wall in the hall tomorrow"] = false, ["the lift is out of order every day"] = false,
}) do
  eq(FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }).unsure or false, want, "perhaps a memory: " .. text)
end

-- A moment in the past tense needs no day to be a memory. A wrong memory is worse than a
-- wrong to-do: what may be a job, a thing or news to be seen to is none.
do
  local function read(text, more)
    local opts = { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  for _, text in ipairs({
    "Lena and Theo built a snowman", "Theo swam 25 metres!", "We had pancakes on the balcony", "Oskar slept in the sink", "First day of school for Theo",
    "Theo's first tooth", "Theo lost his first tooth", "Lena finally climbed the red route", "I laughed until I cried", "we sat in the sun",
    "We had pancakes, eggs and tea in bed", "Lena, Theo and Helga danced in the kitchen", "The kids slept in the tent", "Our cat stole the butter",
    "Theo sang the whole way home", "Lena baked with Helga", "Lena and Theo baked bread", "Theo visited Grandpa", "The kids painted eggs", "Theo fell off his bike and laughed", "They jumped into the lake", "Theo found a hedgehog",
    "Jonas and I danced in the rain", "First snow",
    "Theo wants to be a bin man when he grows up", "Theo called the hospital Papas hotel", "Oskar fell into the bathtub", "Grandma taught Lena to knit",
    "Theo tooth fell out", "Theo's front tooth came out",
    "the moon is following us because it is lonely", "Theo lost his second tooth", 'Theo calls spaghetti "basketti"', "Theo calls spaghetti basketti",
    "Theo calls the vacuum cleaner Rolf", "Theo hates peas now", "Lena scored two goals", "Theo believes the lift is alive", "Theo can tie his shoes",
    "Snowball fight in the yard", "snowman with a carrot nose", "A rainbow over the school", "What a day!", "Theo is a small robot", "Theo is so proud of his drawing",
    "Oskar thinks he is a dog", "Theo and Lena love the snow", "Theo has a wobbly tooth", "Theo cannot say spaghetti", "Theo told Helga that Friday is pizza day",
    "Theo first word was ball", "Theo has invented a word: snoodle", "Theo has learned to whistle",
    "Best pancakes ever", "Oma Helga told us how she met grandpa", "Lena wants to marry the postman", "Funniest dinner guest ever!", "Grandpa sang in the car", "Theo called me a potato",
    "Lena got her orange belt", "Lena got the orange belt today", "Theo got his swimming badge!", "Lena broke her own record", "Theo finished the puzzle", "Theo painted eggs", "Theo spilled milk",
    "Lena planted sunflowers", "Lena turned twelve", "Theo cracked jokes all evening", "today was the best day of the holidays", "Today was fun", "today was Theo's birthday",
  }) do
    local r = read(text)
    eq(r.kind .. " " .. r.title .. " " .. tostring(r.date) .. " " .. tostring(r.guess), "memory " .. text .. " 2026-12-22 true", "told: " .. text)
  end
  for _, text in ipairs({ "Lena's first lead climb, she laughed", "Lena\226\128\153s first lead climb", "Theo fell off the sofa, he laughed" }) do
    local r = read(text)
    eq(r.kind .. " " .. r.title .. " " .. tostring(r.guess), "memory " .. text .. " true", "a moment: " .. text)
  end
  for _, text in ipairs({ "Lena's first swimming lesson", "call Helga, she cried", "Theo's first eye test", "Lena's first lead climb Friday 15:00" }) do
    truthy(read(text).kind ~= "memory", "no moment: " .. text)
  end
  local climb = read("Lena's first lead climb today!")
  eq(climb.kind .. " " .. tostring(climb.date) .. " " .. tostring(climb.guess), "memory 2026-12-22 true", "a first of today")
  truthy(climb.title:find("^Lena's first lead climb"), climb.title)
  for _, text in ipairs({ "Lena's first lead climb today at 15:00", "Lena's first swimming lesson today", "Theo's first dentist appointment today" }) do
    eq(read(text).kind, "event", "but not what is still to come: " .. text)
  end
  for _, text in ipairs({
    "Theo tooth fell out, call the dentist", "Theo tooth brush", "Lena's first payment today",
    "Lena has to call Jonas", "Theo dentist", "Jonas picks up Theo", "Theo calls the school", "Theo can bring cake", "Jonas can pick up Theo", "Theo can stay at Emma's",
    "Theo is at Emma's", "Theo is a guest at Emma's", "Theo lost his jacket", "Theo loves dinosaurs, buy a book", "Jonas believes the invoice is wrong",
    "the washing machine leaks because the seal is broken", "the heating is off because the boiler is cold",
    "call the plumber because the tap is dripping", "Broken lamp in the yard", "Snowman costume for Theo", "Mira told Jonas to buy milk", "Theo can't find his shoes",
    "Theo has toothache", "Theo has lost his jacket", "Theo has run out of socks", "Theo first swim was moved", "Theo has invented a cake, buy flour",
    "Theo needs new boots", "book the painted eggs workshop", "Mira feed the cat", "Jonas: fix the broken lamp", "Lena read chapter 5",
    "sell the used car seat", "Jonas bed sheets", "Theo left his jacket at school", "Theo lost his gloves", "Theo forgot his lunch", "Theo broke his glasses",
    "Theo packed lunch", "Lena lined paper", "Theo coloured pencils", "We had to cancel the plumber", "Theo was invited to a party",
    "Theo grew out of his boots", "School called", "Passport expired", "Dishwasher leaked", "Parcel came for Jonas", "Milk went off", "First aid course",
    "First swim lesson for Theo", "Helga called", "Lena did not get the form", "Theo had breakfast?", "Theo fell, call Helga", "We had visitors, wash the towels",
    "Jonas ordered the tyres", "Theo asthma spray", "Shed key", "Lena signed form", "We need to talk", "Lena speed test", "Kids tired",
    "Car made a noise", "Used nappies", "Theo tired of the bus", "We used the last eggs", "Heating went down", "Theo went missing form",
    "Theo called: pick him up", "Theo called the school", "Theo called the hospital back", "Theo wants to be picked up", "Theo wants to be on the list",
    "Shelf fell into the bathtub", "Picture fell off the wall", "Grandma needs a lift", "Grandma told me to call", "Papa left the keys", "Best shoes for Theo", "Best before check",
    "Lena got lice", "Lena got a new coach", "Lena broke her arm", "Theo finished the milk", "Jonas finished the antibiotics", "Lena missed the bus",
    "today was supposed to be bin day", "today was bin day, call the council", "today was meant for the cellar",
    "Oma told us how to get there", "Jonas told us how much it costs", "Grandpa called", "Aunt Rosa arrived early please ring", "Mum bought milk already",
    "Broken lamp in the hall", "Mira needed at the office", "Theo should have swum", "Lena brought home a letter", "Jonas told me to pay",
  }) do
    eq(read(text).kind, "todo", "no memory: " .. text)
  end
  eq(read("We need milk").kind, "shopping", "needed")
  eq(read("Lena: homework is due Friday").kind, "todo", "due is no saying")
  eq(read("We had dinner planned for Friday").kind == "memory", false, "a day to come")
  eq(read("Theo swam at 15:30 tomorrow").kind, "event", "a time to come")
  eq(read("Theo built a boat", { day = "2026-12-24" }).kind, "todo", "under the Add of a day it stays a plan")
  eq(read("Lena read chapter 5").unsure, true, "an unclear one gets the offer")
  -- A full date that is over is no plan, and a day in what somebody says is none of its own.
  local lake = read("what a lovely evening at the lake 14 July 2024")
  eq(lake.kind .. " " .. lake.date, "memory 2024-07-14", "a day two years ago")
  eq(read("evening at the lake 14 July 2024").kind, "memory", "also without a word that says so")
  eq(read("pay the invoice of 14 July 2024").kind, "todo", "but not what is to be paid")
  eq(read("Mira works late Thursday").kind, "event", "a day to come is no memory")
  eq(read("School says Friday is off").title, "School says Friday is off", "nothing is cut out of the middle")
  eq(read("School says Friday is off").date, "2026-12-25", "though it is the day")
  eq(read("Doctor said Theo check-up on 14 January 15:30").kind, "event", "an appointment somebody passes on")
  eq(read("snow castle in the garden Sunday").may_be_past, true, "a day that may have been offers the memory")
  eq(read("sign the school form by Friday").may_be_past, nil, "and a job does not")
  local sunday = read("Sunday was the best day of the holidays")
  eq(sunday.kind .. " " .. sunday.date, "memory 2026-12-20", "a weekday that was")
  eq(read("today was the swimming lesson at 16:00").kind, "event", "with a time it is one of the plan")
  eq(read("Theo coloured pencils").unsure, true, "three words with a deed as well")
  eq(read("Theo red boots").unsure, nil, "but not three words without one")
  eq(read("memory: Theo swam").guess, nil, "what she said herself is no guess")
  for text, want in pairs({ ["memory Lena swam a length"] = "memory Lena swam a length", ["Memory of the lake day"] = "memory the lake day", ["memory card for the camera"] = "todo memory card for the camera",
    ["memory stick"] = "todo memory stick", ["memory game with Theo"] = "todo memory game with Theo", ["memory"] = "todo memory" }) do
    local r = read(text)
    eq(r.kind .. " " .. r.title .. tostring(r.guess), want .. "nil", "without a colon: " .. text)
  end
  -- Told by its words, and sure or not.
  for text, want in pairs({ ["Theo wrote his name for the first time"] = "memory true", ["Lena climbed her first 6a yesterday"] = "memory true", ["Lena, Theo and Jonas built a raft"] = "memory true",
    ["Theo's face when he saw the snow"] = "memory true", ["The zoo was great"] = "memory true", ["Lena was great at the competition"] = "memory true", ["Theo broke his glasses yesterday"] = "memory nil",
    ["Oskar slept in the washing basket"] = "memory nil", ["the plumber was great, call him again"] = "todo nil", ["The film was great but too long"] = "todo nil", ["Was the zoo great?"] = "todo nil", ["Theo lost his jacket"] = "todo nil" }) do
    local r = read(text)
    eq(r.kind .. " " .. tostring(r.sure), want, "sure or not: " .. text)
  end

  -- With a photo: a day to come, a time and a job stay what they are.
  local function with(text, ...) local r = read(text, { photos = true, photo_days = { ... } }) return r.kind .. " " .. (r.date or "-") .. " " .. (r.time or "-") end
  for text, want in pairs({
    ["Dentist Friday 15:30"] = "event 2026-12-25 15:30", ["school trip 14 January"] = "event 2027-01-14 -", ["Theo dentist Friday"] = "event 2026-12-25 -",
    ["Jonas: fix the lamp"] = "todo - -", ["Sign the form"] = "todo - -", ["Theo needs new boots"] = "todo - -", ["return this"] = "todo - -",
    ["call Helga about it"] = "todo - -", ["to-do: snowman"] = "todo - -", ["gift idea: this lamp for Helga"] = "gift_idea - -", ["buy milk"] = "shopping - -",
    ["water the plants every week"] = "todo 2026-12-22 -", ["lasagne for dinner Friday"] = "dinner 2026-12-25 -", ["swim lesson 9:30"] = "event 2026-12-22 09:30",
    ["dentist yesterday 15:30"] = "event 2026-12-21 15:30",
    ["Theo with his snowman"] = "memory 2026-12-22 -", ["Paint everywhere, also on Theo"] = "memory 2026-12-22 -", ["Snow, sledge and cocoa"] = "memory 2026-12-22 -",
    ["pizza for dinner"] = "memory 2026-12-22 -", ["The lake yesterday"] = "memory 2026-12-21 -", ["New bike!"] = "memory 2026-12-22 -",
    ["walk in the snow"] = "memory 2026-12-22 -", ["Theo"] = "memory 2026-12-22 -",
  }) do
    eq(with(text), want, "with a photo: " .. text)
  end
  eq(with("At the lake on Sunday", "2026-12-20"), "memory 2026-12-20 -", "a photo of that Sunday")
  -- A story may tell what somebody does every week, and what somebody said may open like a job.
  for _, text in ipairs({ "Every Sunday we walk to the lake, today it was frozen", "Lena is a pirate who only eats fish on Tuesdays", "Theo explained that on Wednesdays the sea is closed",
    "Lena sang every day this week", "Every morning the same: porridge on the ceiling", "Theo eats snow every winter", "Call me captain, said Theo to the horse", "Pay attention mama, says Theo",
    "Buy a boat, says Theo", "Buy me a dragon, Theo said",
    "The bakery lady gives Theo a roll every Saturday, and today he gave one back to her, wrapped in a napkin, from a bakery of his own" }) do
    eq(with(text, "2026-12-20"):match("^%S+"), "memory", "with a photo: " .. text)
    eq(read(text, { photos = true, photo_days = { "2026-12-20" } }).title, text, "in all its words")
  end
  for text, want in pairs({ ["Theo swimming every Tuesday 16:30"] = "event", ["swimming every Tuesday"] = "event", ["Pay the milkman every Friday"] = "todo", ["Lena classes every Monday"] = "todo",
    ["choir every morning 9:00"] = "event" }) do
    eq(with(text, "2026-12-20"):match("^%S+"), want, "a timetable in the photo: " .. text)
  end
  -- One from before today: a time in the words is when it was, and only a day to come is a plan.
  for text, want in pairs({
    ["Lunch with Oma at 12"] = "memory", ["School play 18:00"] = "memory", ["Concert at 7"] = "memory", ["Up at 5 to see the sunrise"] = "memory", ["swim lesson 9:30"] = "memory",
    ["Clean the litter box, Oskar helped"] = "memory", ["Eating ice cream in December"] = "memory", ["Call me Captain Theo"] = "memory", ["The cat sat on the sofa at 7"] = "memory",
    ["dentist Friday 15:00"] = "event 2026-12-25 15:00", ["dentist tomorrow 10:00"] = "event 2026-12-23 10:00", ["dentist today 15:00"] = "event 2026-12-22 15:00", ["choir every Tuesday 19:00"] = "event 2026-12-22 19:00",
    ["fix the lamp"] = "todo - -", ["call the plumber"] = "todo - -", ["call the plumber at 9"] = "todo", ["Jonas: fix the lamp"] = "todo - -", ["fix the lamp, Theo broke it"] = "todo - -", ["buy milk"] = "shopping - -", ["call me back"] = "todo - -",
  }) do
    local got = with(text, "2026-08-17", "2026-08-18")
    eq(want:find(" ") and got or got:match("^%S+"), want, "with a photo of August: " .. text)
  end
  local play = read("School play 18:00", { photos = true, photo_days = { "2026-08-17" } })
  eq(play.title .. tostring(play.guess), "School play 18:00true", "all the words, and a guess")
  eq(with("School play 18:00", "2026-08-17", "2026-12-22"), "event 2026-12-22 18:00", "not with one of today among them")
  eq(with("Choir on Sunday", "2026-12-22"), "todo 2026-12-27 -", "a photo of the letter that says so")
  -- A day in the words of a photo is one that has been, whatever could be planned for it.
  for text, want in pairs({
    ["Lena and Jonas at the zoo on Sunday"] = "2026-12-20", ["Trip to the zoo with Helga on 3 December"] = "2026-12-03", ["Visit from Helga this morning"] = "2026-12-22",
    ["Theo lost another tooth at 7:30"] = "2026-12-22", ["Lunch with Helga on Sunday"] = "2026-12-20", ["Lena at the dentist on Friday"] = "2026-12-18", ["Walk to the lake on Saturday"] = "2026-12-19",
    ["Theo fell asleep Saturday 18:00"] = "2026-12-19", ["Skating on 14 January"] = "2026-01-14", ["Camping this weekend"] = "2026-12-19", ["Theo wrote a letter to the moon"] = "2026-12-22",
    ["Theo with his invitation"] = "2026-12-22", ["Happy new year 2024"] = "2024-01-01", ["New Year's Eve 2023"] = "2023-12-31", ["Beach day in August"] = "2026-08-15",
  }) do
    eq(with(text), "memory " .. want .. " -", "a caption: " .. text)
  end
  eq(with("Lena and Jonas at the zoo on Sunday", "2026-08-15"):match("^%S+"), "memory", "also with a photo of August")
  eq(with("School trip to the lake on 14 January", "2026-01-14"), "memory 2026-01-14 -", "and with a photo of that very day")
  -- Clearly a plan, or a paper.
  for text, want in pairs({
    ["dentist Friday 10:00"] = "event 2026-12-25 10:00", ["sign the school form by Friday"] = "todo 2026-12-25 -", ["tickets for the zoo"] = "todo - -", ["letter from school"] = "todo - -",
    ["appointment card"] = "todo - -", ["invitation Emma's party Saturday 14:00"] = "event 2026-12-26 14:00", ["Emma's party Saturday 14:00"] = "event 2026-12-26 14:00", ["school closed on Friday"] = "event 2026-12-25 -",
    ["Zoo tomorrow"] = "event 2026-12-23 -", ["Theo football Saturday 10:00"] = "event 2026-12-26 10:00", ["Theo's party in 2 weeks"] = "event 2027-01-05 -", ["Lena dentist 7.1.2027"] = "event 2027-01-07 -",
    ["Skiing in February 2027"] = "todo 2027-02-01 -",
  }) do
    eq(with(text), want, "a plan or a paper: " .. text)
  end
end

-- A time that is no single day: the day it is kept under, and the words that say so.
for text, want in pairs({
  ["Christmas 2024 at Helga's"] = "2024-12-25 Christmas 2024", ["Christmas at Helga's 2024"] = "2024-12-25 Christmas 2024", ["Skiing in February 2024"] = "2024-02-15 in February 2024",
  ["skiing, feb 2024"] = "2024-02-15 feb 2024", ["Beach day in August"] = "2026-08-15 in August", ["Baking in December"] = "2026-12-22 in December", ["last summer at the lake"] = "2026-07-15 last summer",
  ["summer 2023"] = "2023-07-15 summer 2023", ["Summer holiday 2023"] = "2023-07-15 Summer 2023", ["winter 2023"] = "2023-01-15 winter 2023", ["2019"] = "2019-07-01 2019", ["Lake Example 2019."] = "2019-07-01 2019",
  ["2019 at the lake"] = "2019-07-01 2019", ["Easter 2024"] = "2024-03-31 Easter 2024", ["Easter 2025"] = "2025-04-20 Easter 2025", ["last Christmas"] = "2025-12-25 last Christmas", ["12 August at the lake, 2024"] = "2024-08-12 12 August",
  ["2000 piece puzzle"] = "-", ["Christmas tree"] = "-", ["Theo and May at the pool"] = "-", ["we may go"] = "-", ["skiing in February 2027"] = "-", ["2031"] = "-", ["Theo says in 2019 he was a fish"] = "-",
}) do
  local day, said = FH.capture.day_told(text, "2026-12-22")
  eq(day and day .. " " .. said or "-", want, "about when: " .. text)
end
eq(FH.capture.past_day("Beach day in August", "2026-12-22"), nil, "which decides nothing about what a line is")

-- A day inside of what somebody says is part of the saying, and one outside of it is the day.
for text, want in pairs({
  ["Theo says he will marry the moon on Friday"] = false, ["Theo says tomorrow is made of yesterday"] = false, ["Theo says that on Monday he is a dinosaur"] = false,
  ["Theo: on Monday I am a dinosaur"] = false, ["Theo asked if yesterday can come back"] = false, ["Theo thinks last Sunday was his birthday"] = false,
  ["Theo said on Monday he is a dinosaur"] = false, ["Lena told us that on Sunday the shop is closed"] = false, ["Theo wants to be a fish on Friday"] = false,
  ["Lena won the climbing competition on Saturday"] = "2026-12-19", ["Yesterday Theo said the moon is tired"] = "2026-12-21", ["On Sunday Theo said he is a fish"] = "2026-12-20",
  ["Theo said yesterday that the moon is tired"] = "2026-12-21", ["what Theo said on Sunday"] = "2026-12-20", ["Lena told us on Sunday why cats purr"] = "2026-12-20",
}) do
  eq(FH.capture.past_day(text, "2026-12-22") or false, want, "the day of a saying: " .. text)
end
for _, text in ipairs({ "Theo says he will marry the moon on Friday", "Theo says tomorrow is made of yesterday", "Theo says that on Monday he is a dinosaur" }) do
  eq(show(text), "memory | " .. text .. " | 2026-12-22 | - | - | Theo", "a saying stays whole: " .. text)
end

-- A relative day goes out of the words, where the day stands beside them.
for text, want in pairs({
  ["baked cookies yesterday"] = "baked cookies|yesterday", ["Theo swam 25 metres yesterday!"] = "Theo swam 25 metres!|yesterday",
  ["Yesterday we baked cookies"] = "We baked cookies|Yesterday", ["yesterday, rain all day"] = "rain all day|yesterday",
  ["Theo lost a tooth, the day before yesterday"] = false, ["Yesterday was a good day"] = false, ["Rained yesterday"] = false,
  ["better than yesterday"] = false, ["Theo: I was a bird yesterday"] = false, ['He says "I flew yesterday"'] = false, ["Theo said it snowed yesterday"] = false,
  ["the cat ate the soup last night"] = false, ["yesterday morning in the snow"] = false, ["rain on Sunday"] = false, ["we ate on 21 December"] = false,
  ["It rained\nyesterday"] = false, ["Yesterday Theo\nsang"] = false,
}) do
  local rest, said = FH.capture.without_day(text, "2026-12-21", "2026-12-22")
  eq(said and (rest .. "|" .. said) or rest == text and false, want, "without its day: " .. text)
end
for text, want in pairs({
  ["Theo rode without stabilisers on Sunday"] = "Theo rode without stabilisers|on Sunday", ["we got lost last Sunday"] = "we got lost|last Sunday",
  ["On Sunday we got lost"] = "We got lost|On Sunday", ["Sunday morning pancakes"] = false, ["Lena sang the day before yesterday."] = "Lena sang.|the day before yesterday",
  ["Lena sang 2 days ago"] = "Lena sang|2 days ago", ["sledging and cocoa Sunday"] = false,
}) do
  local rest, said = FH.capture.without_day(text, "2026-12-20", "2026-12-22")
  eq(said and (rest .. "|" .. said) or rest == text and false, want, "without its day: " .. text)
end

eq(FH.capture.parse("This weekend was lovely", { today = "2026-12-22" }).date, "2026-12-19", "the weekend that was")

-- The day in the words of a memory: 2026-12-22 is a Tuesday.
for text, want in pairs({
  ["yesterday"] = "2026-12-21 yesterday", ["The day before yesterday, rain"] = "2026-12-20 day before yesterday",
  ["on Sunday."] = "2026-12-20 on Sunday", ["last Tuesday he sang"] = "2026-12-15 last Tuesday", ["Tuesday"] = "2026-12-15 Tuesday",
  ["We sat on Sat"] = "2026-12-19 on Sat", ["3 weeks ago"] = "2026-12-01 3 weeks ago", ["a month ago"] = "2026-11-22 a month ago",
  ["two years ago"] = "2024-12-22 two years ago", ["on 24 December"] = "2025-12-24 on 24 December",
  ["the 12th of August 2024, late"] = "2024-08-12 12th of August 2024", ["August 12"] = "2026-08-12 August 12",
  ["on 12.8."] = "2026-08-12 on 12.8", ["12.8.2023"] = "2023-08-12 12.8.2023", ["This morning on the bus, not on Sunday"] = "2026-12-22 This morning",
  ["he waits for Sunday"] = false, ["every Sunday"] = false, ["on Sundays"] = false, ["next Friday"] = false, ["we sat in the sun"] = false,
  ["ate 3/4 of the cake"] = false, ["she said 2 may come"] = false, ["on 12 August 2030"] = false, ['Theo: "I was a bird yesterday"'] = false,
  ["“yesterday” is his new word"] = false, ["the soup from yesterday"] = false, ["31 February"] = false, [""] = false,
}) do
  local iso, said = FH.capture.past_day(text, "2026-12-22")
  eq(iso and (iso .. " " .. said) or false, want, "past day: " .. text)
end

do
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }) end
  eq(read("swim every Monday until 1 March").until_day, "2027-03-01", "until ends a repeat")
  eq(table.concat(read("swimming every Tuesday, Wednesday and Thursday 16:00").also, " "), "2026-12-23 2026-12-24", "several weekdays")
  for _, line in ipairs({ "holiday 20 July to 27 July", "holiday from 20 to 27 July", "holiday 20-27 July", "holiday 20.7.-27.7.", "holiday 20.7. - 27.7." }) do
    local r = read(line)
    eq(r.title .. " " .. r.date .. " " .. tostring(r.ends_on), "holiday 2027-07-20 2027-07-27", line)
  end
  eq(read("holiday 20 to 27 December").date, "2026-12-20", "a stretch that is under way")
  eq(read("holiday 28 December to 3 January").ends_on, "2027-01-03", "over the new year")
  local stay = read("Lena sleepover at Emma's Saturday 18:00 to Sunday 10:00")
  eq(tostring(stay.time_to) .. " " .. tostring(stay.ends_on), "10:00 nil", "a night away ends in the morning")
  stay = read("camp Friday 16:00 to Sunday 12:00")
  eq(stay.title .. " " .. stay.time .. " " .. stay.ends_on, "camp (until 12:00) 16:00 2026-12-27", "a longer one takes several days")
  eq(read("Fri 25 Dec to Sun 27 Dec Grandma visits").ends_on, "2026-12-27", "with the weekdays said as well")
  eq(read("swimming every Wed 16:00 for 10 weeks").until_day, "2027-03-02", "for ten weeks")
  eq(read("swimming every Wed 16:00 10 times").until_day, "2027-02-24", "ten times")
  local place = read("Mira dentist 5 Jan 8:30, Example Street 4")
  eq(place.title .. " | " .. tostring(place.location), "Mira dentist | Example Street 4", "where it is")
  eq(read("call the plumber, Example Street 4").title, "call the plumber, Example Street 4", "a to-do keeps it in its name")
  eq(read("dentist Friday 15:30, bring the 2 forms").location, nil, "a second thought is no place")
  local family = { { id = 1, name = "Helga Example", short = "Helga", role = "grandparent" }, { id = 2, name = "Theo Example", short = "Theo", home = true, birthday = "2019-05-01" } }
  local function told(text) return FH.capture.parse(text, { today = "2026-12-22", people = family }) end
  eq(told("Grandma eye clinic Monday 11:15").person_id, 1, "the only grandparent")
  eq(told("Grandma picks up Theo Friday 15:00").with, "Helga", "and who picks up")
  eq(told("Mum eye clinic Monday 11:15").whois, "Mum", "an unknown name is asked about")
  family[1].called = { mum = true }
  eq(told("Mum eye clinic Monday 11:15").person_id, 1, "and known from then on")
  eq(read("bus 5 to 8").ends_on, nil, "two numbers are no dates")
  eq(read("Theo dentist Friday 15:30 with Mira").with, "Mira", "who comes along")
  truthy(read("change filter every 9 days").hint:find("“every 9 days”", 1, true), "an unknown repeat is said")
  eq(read("water the plants every week").hint, nil, "a known one is not")
end

local function items(text) return table.concat(FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }).items or {}, "|") end
eq(items("we are out of dishwasher tablets"), "dishwasher tablets", "out of")
eq(items("buy milk, eggs and bread"), "milk|eggs|bread", "a list of things")
eq(items("shopping: 2 l milk; candles"), "2 l milk|candles", "a semicolon separates too")

-- Two people with the same first name are never guessed between.
do
  local r = FH.capture.parse("Alex: feed the cat", { today = "2026-12-22", people = { { id = 1, name = "Alex A" }, { id = 2, name = "Alex B" } } })
  eq(r.person_id, nil, "an ambiguous name assigns nobody")
  eq(r.title, "Alex: feed the cat", "and stays in the title")
end
eq(FH.capture.parse("", { today = "2026-12-22" }).title, "", "an empty line has an empty title")

eq(table.concat(FH.capture.items("1,5 l milk, eggs and bread"), "|"), "1,5 l milk|eggs|bread", "a decimal comma does not split")
eq(table.concat(FH.capture.items("gift for Lena (climbing chalk, size M), wrap (red and green; 2 m) and tape"), "|"),
  "gift for Lena (climbing chalk, size M)|wrap (red and green; 2 m)|tape", "nor does what is in brackets")
eq(table.concat(FH.capture.items("milk (2, bread"), "|"), "milk (2|bread", "a bracket that is never closed is none")
do
  local function recipe(text)
    local name, needs = FH.capture.recipe(text)
    return tostring(name) .. "|" .. table.concat(needs or {}, "|")
  end
  eq(recipe("recipe pancakes: 200 g flour, 2 eggs, 1,5 dl milk"), "pancakes|200 g flour|2 eggs|1,5 dl milk", "a recipe in one line")
  eq(recipe("Recipe for toast: bread, cheese"), "toast|bread|cheese", "with bare names")
  eq(recipe("recipe: pancakes"), "nil|", "nothing without a name")
  eq(recipe("find the recipe for pancakes: ask Mum"), "nil|", "nor in the middle of a line")
  eq(recipe("recipe for the cake: ask Helga"), "nil|", "nor where one thing without a number follows")
  eq(recipe("recipe porridge: 50 g oats"), "porridge|50 g oats", "one ingredient with an amount will do")
end
eq(items("buy oranges and salt and pepper"), "oranges|salt and pepper", "a pair stays whole")
eq(items("buy Mac and Cheese, fish and chips and 1 l half and half"), "Mac and Cheese|fish and chips|1 l half and half", "whatever its case, and between others")
eq(items("buy salt and vinegar crisps and sandals"), "salt and vinegar crisps|sandals", "a pair with a noun behind it, and an 'and' inside a word")

do
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }) end
  eq(read("piano every monday 17:00 until june").until_day, "2027-06-30", "until a month is until its last day")
  eq(read("dentist 31 feb 10:00").hint, "“31 feb” could not be read as a date.", "it says what it did not understand")
  truthy(read("piano every monday 17:00 until summer").hint:find("until summer", 1, true), "also of an end")
  eq(read("football theo tuesdays and thursdays 16:00").also[1], "2026-12-24", "two weekdays")
  eq(read("Jonas nights Mon to Wed").ends_on, "2026-12-30", "the Wednesday after that Monday")
  eq(table.concat(read("Jonas late shift Mon, Tue and Thu 13:30").also, " "), "2026-12-29 2026-12-31", "a list of weekdays")
  eq(read("Jonas and Lena climbing saturday 10:00").with, "Lena", "two names")
  eq(read("football Theo sat 10-11:30").time_to, "11:30", "and when it ends")
  truthy(read("clean the fridge on the second weekend of every month").hint:find("cannot repeat", 1, true), "a rhythm it does not know")
  eq(read("Jonas night shift Mon 21:00-6:00").time_to, "06:00", "over midnight")
  eq(read("Jonas early 6-2 Friday").time_to, "14:00", "a shift")
  eq(read("yoga Wed from 18:30 until 19:45").time_to, "19:45", "in words")
  eq(read("party Friday 6-7:30pm").time_to, "19:30", "with pm")
  truthy(read("train Friday 5:30").hint:find("write 17:30", 1, true), "a guess is said")
  eq(read("Jonas early shift 5:30 Friday").hint, nil, "early is no guess")
  eq(read("buy milk").hint, nil, "nothing to say otherwise")
end

-- Lines that a fifth reader typed.
do
  local kid = { { id = 3, name = "Theo Example", birthday = "2021-03-04" }, PEOPLE[1], PEOPLE[2] }
  local function read(text)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = kid, me = PEOPLE[1] })
    return table.concat({ r.kind, r.title, r.date or "-", r.time or "-", r.time_to or "-", r.person_name or "-" }, " | ")
  end
  for text, want in pairs({
    ["Friday lentil soup for dinner"] = "dinner | lentil soup | 2026-12-25 | - | - | -",
    ["Fri lentil soup for dinner"] = "dinner | lentil soup | 2026-12-25 | - | - | -",
    ["lentil soup on Friday for dinner"] = "dinner | lentil soup | 2026-12-25 | - | - | -",
    ["pizza for dinner"] = "dinner | pizza | 2026-12-22 | - | - | -",
    ["party Saturday 3 to 5pm"] = "event | party | 2026-12-26 | 15:00 | 17:00 | -",
    ["party Saturday 3pm to 5pm"] = "event | party | 2026-12-26 | 15:00 | 17:00 | -",
    ["party Saturday 11 to 1pm"] = "event | party | 2026-12-26 | 11:00 | 13:00 | -",
    ["dentist Sat 11"] = "event | dentist | 2026-12-26 | 11:00 | - | -",
    ["paediatrician called, vaccination in March"] = "todo | paediatrician called, vaccination | 2027-03-31 | - | - | -",
    ["swimming bag for Theo every Friday"] = "todo | swimming bag for Theo | 2026-12-25 | - | - | -",
    ["present for Theo by Friday"] = "todo | present for Theo | 2026-12-25 | - | - | -",
    ["buy boots for Theo Friday"] = "todo | buy boots for Theo | 2026-12-25 | - | - | -",
    ["parents evening Thursday 19:00, bring a pen"] = "event | parents evening | 2026-12-24 | 19:00 | - | -",
    ["party on New Year's Eve 20:00"] = "event | party | 2026-12-31 | 20:00 | - | -",
    ["dentist next week Tuesday 9"] = "event | dentist | 2026-12-29 | 09:00 | - | -",
    ["Jonas nights 4 5 6 January"] = "event | Jonas nights | 2027-01-04 | - | - | Jonas Example",
    ["Jonas nights 12 and 19 January 21:00"] = "event | Jonas nights | 2027-01-12 | 21:00 | - | Jonas Example",
    ["Theo swimming every Tuesday 16:00 from January"] = "event | Theo swimming | 2027-01-05 | 16:00 | - | Theo Example",
    ["bins every 1st and 3rd Thursday"] = "todo | bins | 2027-01-07 | - | - | -",
    ["renew passport 8 weeks before 3 March"] = "todo | renew passport | 2027-01-06 | - | - | -",
    ["pay rent by the end of the month"] = "todo | pay rent | 2026-12-31 | - | - | -",
    ["pay rent by end of next month"] = "todo | pay rent | 2027-01-31 | - | - | -",
    ["tidy the cellar by the end of the week"] = "todo | tidy the cellar | 2026-12-27 | - | - | -",
    ["someone has to call the plumber"] = "todo | call the plumber | - | - | - | -",
    ["we have to fix the tap on Friday"] = "todo | fix the tap | 2026-12-25 | - | - | -",
    ["swimming lesson moved to Thursday 17:00"] = "event | swimming lesson moved | 2026-12-24 | 17:00 | - | -",
    ["cake for the school party on Friday"] = "todo | cake for the school party | 2026-12-25 | - | - | -",
    ["day off Jonas Friday"] = "event | day off Jonas | 2026-12-25 | - | - | Jonas Example",
    ["Theo spelling test mon"] = "event | Theo spelling test | 2026-12-28 | - | - | Theo Example",
    ["presents ready by Christmas"] = "todo | presents ready | 2026-12-25 | - | - | -",
    ["Christmas party Friday"] = "event | Christmas party | 2026-12-25 | - | - | -",
    ["egg hunt at Easter 10:00"] = "todo | egg hunt at Easter 10:00 | - | - | - | -",
    ["dentist 9 10 January"] = "event | dentist 9 | 2027-01-10 | - | - | -",
    ["everyone tidy up today"] = "todo | tidy up | 2026-12-22 | - | - | -",
    ["zoo Saturday 10:00 all of us"] = "event | zoo | 2026-12-26 | 10:00 | - | -",
    ["call school this afternoon"] = "todo | call school (afternoon) | 2026-12-22 | - | - | -",
    ["Jonas on call 24 and 25 December"] = "event | Jonas on call | 2026-12-24 | - | - | Jonas Example",
    ["oat milk"] = "shopping | oat milk | - | - | - | -",
    ["cat food is empty"] = "shopping | cat food | - | - | - | -",
    ["bread and butter"] = "shopping | bread, butter | - | - | - | -",
    ["wine tasting"] = "todo | wine tasting | - | - | - | -",
    ["chopped tomatoes"] = "shopping | chopped tomatoes | - | - | - | -",
    ["end of January: book summer camp"] = "todo | book summer camp | 2027-01-31 | - | - | -",
    ["weekend: clean the cellar"] = "todo | clean the cellar | 2026-12-26 | - | - | -",
    ["Theo football every Saturday until March"] = "event | Theo football | 2026-12-26 | - | - | Theo Example",
    ["gift idea for Theo: scarf"] = "gift_idea | scarf | - | - | - | Theo Example",
    ["finish the book till Friday"] = "todo | finish the book | 2026-12-25 | - | - | -",
  }) do eq(read(text), want, text) end
  local r = FH.capture.parse("yoga every Monday and Thursday 18:00", { today = "2026-12-22", people = PEOPLE })
  eq(r.date .. " " .. r.also[1], "2026-12-24 2026-12-28", "the nearer day first")
  r = FH.capture.parse("Jonas on call 24 and 25 December", { today = "2026-12-22", people = PEOPLE })
  eq(r.ends_on, "2026-12-25", "two days in one")
  r = FH.capture.parse("Jonas and Lena clean the bikes on Saturday", { today = "2026-12-22", people = PEOPLE })
  eq(r.kind .. " " .. tostring(r.person_name) .. " " .. tostring(r.with), "todo Jonas Example Lena", "a job of two")
  -- Round 27: evenings, both of two, nights, days that are not there, errands.
  local function reads(text) return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }) end
  for text, time in pairs({ ["babysitter friday 7"] = "19:00", ["date night fri 8"] = "20:00", ["choir rehearsal wednesday 8"] = "20:00", ["Jonas home thu 7"] = "19:00", ["babysitter saturday 9"] = "09:00", ["yoga fri 7"] = "07:00" }) do
    eq(reads(text).time, time, text)
  end
  eq(FH.capture.other_half("yoga fri 7", reads("yoga fri 7")), "19:00", "seven in the morning, or in the evening")
  eq(FH.capture.other_half("yoga fri 7:00", reads("yoga fri 7:00")), nil, "seven it is")
  eq(FH.capture.other_half("train fri 7", reads("train fri 7")), nil, "a train is caught in the morning")
  for _, text in ipairs({ "swimming Theo and Lena sat 10", "swimming with Theo and Lena sat 10" }) do
    r = reads(text)
    eq(r.kind .. " " .. r.title .. " " .. tostring(r.person_name) .. " " .. tostring(r.with), "event swimming Theo Example Lena", text)
  end
  eq(reads("Theo and Lena haircut saturday").kind, "event", "a haircut of two is one as well")
  r = reads("Jonas 3 nights from friday")
  eq(r.kind .. " " .. r.date .. " " .. tostring(r.ends_on), "event 2026-12-25 2026-12-28", "three nights")
  r = reads("form 31 feb")
  eq(tostring(r.date) .. r.hint, "nil“31 feb” could not be read as a date.", "no such day")
  for text, thing in pairs({ ["get milk on the way home"] = "milk", ["pick up milk"] = "milk", ["grab bread"] = "bread", ["fetch bread from the bakery"] = "bread from the bakery", ["Milk. Bread. Bananas."] = "Milk|Bread|Bananas" }) do
    r = reads(text)
    eq(r.kind .. " " .. table.concat(r.items or {}, "|"), "shopping " .. thing, text)
  end
  eq(reads("pick up Theo friday 15:00").kind == "shopping", false, "a child is not bought")
  r = FH.capture.parse("dentist next Monday 9:00", { today = "2026-12-22", people = PEOPLE, day = "2026-12-25" })
  eq(r.title .. " " .. r.date, "dentist 2026-12-28", "next Monday is next Monday under Friday's Add too")
  read = function(line) return FH.capture.parse(line, { today = "2026-12-22", people = PEOPLE }) end
  r = read("Jonas early Mon Tue Wed 6:00")
  eq(r.title .. " " .. r.date .. " " .. table.concat(r.also, " ") .. " " .. r.time, "Jonas early 2026-12-28 2026-12-29 2026-12-30 06:00", "days without a comma")
  r = read("Jonas nights 12 and 19 January 21:00")
  eq(r.also[1], "2027-01-19", "two single days")
  eq(read("Jonas nights 4 5 6 January").ends_on, "2027-01-06", "three in a row are one stretch")
  eq(read("bins every 1st and 3rd Thursday").also[1], "2027-01-21", "and the third")
  eq(read("egg hunt at Easter 10:00").hint, "“Easter” could not be read as a date.", "never today instead")
  r = read("Lena and Jonas take turns emptying the dishwasher every day")
  eq(r.kind .. " " .. r.title .. " " .. r.repeats .. " " .. r.person_name .. " " .. r.with, "todo emptying the dishwasher daily Lena Example in turns with Jonas", "one after the other")
  eq(read("bins every 1st and 3rd Thursday").repeats, "month_weekday", "twice a month")
  eq(read("Theo swimming every Tuesday 16:00 from January").repeats, "weekly", "weekly, from January")
  truthy(read("take turns with the bins every week").hint:find("Who takes turns", 1, true), "asks who")
  r = read("Jonas and Lena alternate bins every week")
  eq(r.title .. " " .. r.person_name .. " " .. r.with, "bins Jonas Example in turns with Lena", "the short way to say it")
  eq(read("everyone tidy up today").with, "all of us", "a job of all is settled")
  eq(read("zoo Saturday 10:00 all of us").with, "all of us", "and so is an outing")
  eq(FH.capture.parse("bike pump", { today = "2026-12-22", people = PEOPLE }).thing, true, "a thing may be something to buy")
  eq(FH.capture.parse("sort cellar", { today = "2026-12-22", people = PEOPLE }).thing, nil, "a job is not")
end

-- What the fresh reviewer typed: evenings, the writer's own part, and two things in one line.
do
  local HOUSE = { { id = 1, name = "Mira Example", short = "Mira", home = true, birthday = "1984-03-03" }, { id = 2, name = "Jonas Example", short = "Jonas", home = true, birthday = "1983-12-31" },
    { id = 3, name = "Theo Example", short = "Theo", home = true, birthday = "2020-05-05" }, { id = 5, name = "Helga Example", short = "Helga", home = false } }
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = HOUSE, me = HOUSE[1] }) end
  for text, time in pairs({ ["dinner with Helga tonight at 7"] = "19:00", ["meeting at 8 tonight"] = "20:00", ["movie Saturday evening at 8"] = "20:00", ["concert Saturday night at 9"] = "21:00",
    ["dinner with friends Saturday at 8"] = "20:00", ["dinner with friends Saturday 07:30"] = "07:30", ["breakfast with friends Saturday at 8"] = "08:00", ["swimming Saturday morning at 8"] = "08:00",
    ["dinner Saturday at 8am with friends"] = "08:00", ["run tomorrow at 7"] = "07:00", ["night train Friday 6:30"] = "06:30" }) do
    eq(read(text).time, time, "evening or morning: " .. text)
  end
  local r = read("drinks tonight 8 to 10")
  eq(tostring(r.time) .. " " .. tostring(r.time_to), "20:00 22:00", "both ends are in the evening")
  for text, want in pairs({ ["drive Helga to the eye clinic today 17:30"] = "event Helga Example Mira", ["lunch with Helga today 18:30"] = "event Helga Example Mira", ["Jonas: lunch with Helga today 18:30"] = "event Jonas Example Helga",
    ["take Theo to football tomorrow 16:00"] = "event Theo Example nil", ["my dentist tomorrow 9:00"] = "event Mira Example nil", ["dentist for me tomorrow 9:00"] = "event Mira Example nil",
    ["I have yoga Thursday 18:00"] = "event Mira Example nil", ["my mum Sunday 15:00"] = "event nil nil", ["renew my passport by Friday"] = "todo Mira Example nil",
    ["Jonas: wash my car"] = "todo Jonas Example nil", ["tell Jonas to pick up Theo tomorrow at 3"] = "event Theo Example Jonas", ["tell Helga to bring cake"] = "todo nil nil" }) do
    r = read(text)
    eq(r.kind .. " " .. tostring(r.person_name) .. " " .. tostring(r.with), want, "whose it is: " .. text)
  end
  eq(read("I have yoga Thursday 18:00").title, "yoga", "the words that only say whose are left out")
  for text, want in pairs({ ["buy milk, call the dentist tomorrow"] = "milk|call the dentist tomorrow", ["call the dentist tomorrow, buy milk and eggs"] = "milk,eggs|call the dentist tomorrow",
    ["buy milk, dentist Friday 15:30"] = "milk|dentist Friday 15:30" }) do
    r = read(text)
    eq(table.concat(r.items or {}, ",") .. "|" .. tostring(r.job), want, "shopping and a job: " .. text)
  end
  eq(read("buy milk and eggs tomorrow").job, nil, "a day alone makes no job")
  eq(read("Theo's present: headlamp").kind == "gift_idea" and read("Theo's present: headlamp").person_id, 3, "Theo's present is an idea for him")
  eq(read("Theo playdate Sat afternoon").date, "2026-12-26", "Sat before a part of the day is a day")
  eq(read("Fri 2 Jan parents evening").hint, "“Fri” does not fit: that is Saturday 2 January.", "a weekday that does not fit is said")
  eq(read("Fri 1 Jan parents evening").hint, nil, "one that fits is not")
  eq(read("Jonas buy new tyres by March").date, "2027-03-01", "by March is before it begins")
end

-- A rhythm said another way round.
do
  local HOUSE = { { id = 1, name = "Mira Example", short = "Mira", home = true }, { id = 2, name = "Lena Example", short = "Lena", home = true } }
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = HOUSE, me = HOUSE[1] }) end
  for text, want in pairs({ ["Lena guitar weekly on Mondays 16:15"] = "Lena guitar 2026-12-28 weekly", ["judo every week on Thursdays 15:00"] = "judo 2026-12-24 weekly", ["tennis weekly, Fridays 15:00"] = "tennis 2026-12-25 weekly",
    ["early shift every Mon to Fri 6:00"] = "early shift 2026-12-22 weekdays", ["early shift every Mon-Fri 6:00"] = "early shift 2026-12-22 weekdays", ["recycling biweekly"] = "recycling 2026-12-22 biweekly",
    ["recycling bi-weekly Friday"] = "recycling 2026-12-25 biweekly", ["recycling fortnightly on Fridays"] = "recycling 2026-12-25 biweekly", ["orthodontist every 6 weeks"] = "orthodontist 2026-12-22 six_weekly",
    ["haircut every 8 weeks"] = "haircut 2026-12-22 eight_weekly", ["filter every five weeks"] = "filter 2026-12-22 five_weekly", ["early shift Mon-Fri 6:00"] = "early shift 2026-12-28 nil" }) do
    local r = read(text)
    eq(r.title .. " " .. tostring(r.date) .. " " .. tostring(r.repeats), want, "rhythm: " .. text)
  end
  local r = read("yoga every Mon-Thu 7:00")
  eq(r.date .. " " .. table.concat(r.also, " "), "2026-12-22 2026-12-23 2026-12-24 2026-12-28", "Monday to Thursday are four days")
  truthy(read("water plants twice a week").hint:find("Which days?", 1, true), "twice a week asks for the days")
  truthy(read("feed Oskar twice a day").hint:find("each day once", 1, true), "twice a day is one line a day, and says so")
  r = read("bins on Wednesdays in turns with Lena")
  eq(r.person_name .. ", " .. tostring(r.with), "Mira Example, in turns with Lena", "the writer is the other one")
end

-- Who takes the child stands in both their days, as "with" of the event.
do
  local function read(text, opts)
    local o = { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }
    for k, v in pairs(opts or {}) do o[k] = v end
    return FH.capture.parse(text, o)
  end
  for text, with in pairs({ ["Mira picks up Theo wednesday 12:00"] = "Mira", ["Jonas pick up Theo at 15:00"] = "Jonas", ["Jonas: pick up Theo 15:00"] = "Jonas",
    ["pick Theo up at 15:00 (Jonas)"] = "Jonas", ["Theo pickup 15:00 Lena"] = "Lena", ["Theo to Lena wednesday"] = "Lena", ["Mira drives Theo to the eye clinic Thursday 9:00"] = "Mira",
    ["Theo piano 15:00 Lena"] = "Lena" }) do
    local r = read(text)
    eq(table.concat({ r.kind, tostring(r.person_name), tostring(r.with) }, " | "), "event | Theo Example | " .. with, "taken along: " .. text)
  end
  eq(read("Mira picks up Theo wednesday 12:00").title, "Mira picks up Theo", "the title keeps both")
  eq(read("pick up Theo at 15:00").kind, "todo", "a grown-up, or somebody of unknown age, who is fetched by nobody named is a job")
  local kid = { { id = 3, name = "Theo Example", birthday = "2021-03-04" }, PEOPLE[2] }
  eq(read("pick up Theo at 15:00", { people = kid }).person_name, "Theo Example", "a child nobody is named for is an event about the child")
  eq(read("pick up Theo at 15:00", { people = kid }).kind, "event", "which then asks who goes along")
  eq(read("Jonas: who picks up Theo on Friday?").with, nil, "a question settles nothing")

  -- Another weekday typed under Saturday's Add.
  local function under(text) local r = read(text, { day = "2026-12-26" }) return r.title .. " | " .. r.date end
  eq(under("Lena babysits monday 18:00"), "Lena babysits | 2026-12-28", "a day gone by this week is the next one")
  eq(under("Lena babysits thursday"), "Lena babysits | 2026-12-24", "of the week that is shown")
  eq(under("finish the book before Thursday"), "finish the book before Thursday | 2026-12-26", "a deadline stays with the words")
  eq(under("the Friday parcel"), "the Friday parcel | 2026-12-26", "and so does a weekday that names something")

  eq(FH.capture.second("dentist friday 15:30 and buy milk", "2026-12-22"), "buy milk", "a second thing behind the first")
  eq(FH.capture.second("wash and clean the car friday", "2026-12-22"), nil, "two words for one job")
  eq(FH.capture.second("Theo and Lena dentist friday", "2026-12-22"), nil, "two people")
end

-- A small child is who it is about, and seldom whose job it is; a wish is a gift idea.
do
  local family = { { id = 1, name = "Mira Example", home = true, birthday = "1984-03-03" }, { id = 2, name = "Jonas Example", home = true, birthday = "1983-05-05" },
    { id = 3, name = "Theo Example", home = true, birthday = "2020-05-05" }, { id = 4, name = "Lena Example", home = true, birthday = "2015-05-05" } }
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = family }) end
  local function line(text)
    local r = read(text)
    return table.concat({ r.kind, r.title, r.person_name and r.person_name:match("^%S+") or "-", r.date or "-", r.repeats or "-", r.until_day or "-" }, " | ")
  end
  for text, want in pairs({
    ["Theo needs new shoes"] = "todo | Theo needs new shoes | - | - | - | -", ["Theo needs rain boots by today"] = "todo | Theo needs rain boots | - | 2026-12-22 | - | -",
    ["Theo has a fever"] = "event | Theo has a fever | Theo | 2026-12-22 | - | -", ["Lena needs new laces"] = "todo | Lena needs new laces | - | - | - | -",
    ["Theo gym bag Mondays"] = "todo | Theo gym bag | - | 2026-12-28 | weekly | -", ["bring fruit Friday Theo"] = "todo | bring fruit Theo | - | 2026-12-25 | - | -",
    ["Theo: tidy your room"] = "todo | tidy your room | Theo | - | - | -", ["Theo spelling test Thursday"] = "event | Theo spelling test | Theo | 2026-12-24 | - | -",
    ["Lena pack the climbing bag"] = "todo | pack the climbing bag | Lena | - | - | -",
    ["Lena would love a headlamp for Christmas"] = "gift_idea | headlamp | Lena | - | - | -", ["Lena wants a climbing rope for her birthday"] = "gift_idea | climbing rope | Lena | - | - | -",
    ["Lego set for Theo's birthday"] = "gift_idea | Lego set | Theo | - | - | -", ["book about whales for Theo for Christmas"] = "gift_idea | book about whales | Theo | - | - | -",
    ["cake for Theo's birthday"] = "todo | cake for Theo's birthday | - | - | - | -", ["Theo wants to go home"] = "todo | Theo wants to go home | - | - | - | -",
    ["Theo antibiotics twice a day until Friday"] = "todo | Theo antibiotics twice a day | - | 2026-12-22 | daily | 2026-12-25",
    ["eye drops 3 times a day until Sunday"] = "todo | eye drops 3 times a day | - | 2026-12-22 | daily | 2026-12-27",
    ["Theo wants pizza"] = "todo | Theo wants pizza | - | - | - | -", ["new bike for Theo's birthday"] = "gift_idea | new bike | Theo | - | - | -",
    ["tonight fish fingers"] = "dinner | fish fingers | - | 2026-12-22 | - | -", ["leftovers tonight"] = "dinner | leftovers | - | 2026-12-22 | - | -",
    ["tonight cinema"] = "todo | cinema | - | 2026-12-22 | - | -", ["Lena got an A in maths"] = "memory | Lena got an A in maths | Lena | 2026-12-22 | - | -",
    ["Lena got a letter from school"] = "todo | Lena got a letter from school | Lena | - | - | -",
    ["descale the kettle every 14 days Jonas"] = "todo | descale the kettle | Jonas | 2026-12-22 | biweekly | -", ["clean the filter every 2 months"] = "todo | clean the filter | - | 2026-12-22 | two_monthly | -",
    ["service boiler every year in October"] = "todo | service boiler | - | 2027-10-01 | yearly | -", ["Theo's birthday every 3 March"] = "event | Theo's birthday | Theo | 2027-03-03 | yearly | -",
    ["feed Oskar every morning and evening"] = "todo | feed Oskar (morning and evening) | - | 2026-12-22 | daily | -", ["homework every school day"] = "todo | homework | - | 2026-12-22 | weekdays | -",
    ["buy cat food every 3 weeks"] = "todo | buy cat food | - | 2026-12-22 | three_weekly | -", ["choir every Thursday 19:00 Mira"] = "event | choir | Mira | 2026-12-24 | weekly | -",
    ["chicken and rice Sunday"] = "dinner | chicken and rice | - | 2026-12-27 | - | -", ["milk and eggs Friday"] = "todo | milk and eggs | - | 2026-12-25 | - | -",
    ["Jonas swapped to early on Monday"] = "event | Jonas early shift | Jonas | 2026-12-28 | - | -", ["Jonas swapped his shift on Saturday"] = "event | Jonas swapped his shift | Jonas | 2026-12-26 | - | -",
    ["put the washing on tonight"] = "todo | put the washing on | - | 2026-12-22 | - | -", ["turn the heating on tomorrow"] = "todo | turn the heating on | - | 2026-12-23 | - | -",
    ["defrost the mince for tomorrow"] = "todo | defrost the mince for Wednesday | - | 2026-12-22 | - | -", ["sign Theo's form for tomorrow"] = "todo | sign Theo's form | - | 2026-12-23 | - | -",
    ["bad cold, everyone in bed"] = "memory | bad cold, everyone in bed | - | 2026-12-22 | - | -", ["library opens at 10"] = "note | library opens at 10 | - | - | - | -",
    ["Theo 1.24 m"] = "memory | Theo 1.24 m | Theo | 2026-12-22 | - | -", ["present for Theo's friend Max, party Saturday 15:00"] = "event | Max's party | Theo | 2026-12-26 | - | -",
    ["Lena or Jonas call the bank"] = "todo | Lena or Jonas call the bank | - | - | - | -",
    ["Funny: Theo called the vacuum a noise dragon"] = "memory | Theo called the vacuum a noise dragon | Theo | 2026-12-22 | - | -",
  }) do eq(line(text), want, text) end
  local r = read("vacuum every Saturday Lena and Jonas")
  eq(r.title .. " " .. r.person_name .. " " .. r.with, "vacuum Lena Example Jonas", "both of them, behind the day")
  r = read("Lena or Jonas vacuum every Saturday")
  eq(r.title .. " " .. r.person_name .. " " .. r.with, "vacuum Lena Example in turns with Jonas", "one or the other")
  eq(read("every Friday until 1 December 2026 swimming").hint, "It would end before it begins. Check the days.", "an end before the start")
  eq(read("windows every spring").date .. " " .. read("windows every spring").repeats, "2027-03-01 yearly", "once a year, from its first day")
  truthy(read("windows every blossom").hint:find("“Every blossom” was not read", 1, true), "what is no rhythm is said")
  r = read("we are out of milk, call the plumber")
  eq(table.concat(r.items, "+") .. " and " .. r.job, "milk and call the plumber", "a job is no shopping")
  eq(read("buy milk and call the plumber").job, "call the plumber", "said with an and, too")
  eq(table.concat(read("need milk for tomorrow").items, "+"), "milk", "the day is not its name")
  eq(read("olive oil and parmesan").kind, "shopping", "both are food")
end

-- Round 13: presents, two things in one line, unknown names, looser times.
do
  local family = { { id = 1, name = "Mira Example" }, { id = 2, name = "Jonas Example" }, { id = 3, name = "Theo Example", birthday = "2020-05-05" },
    { id = 4, name = "Lena Example", birthday = "2013-05-05" }, { id = 5, name = "Helga Example", home = false } }
  local function read(text, more)
    local opts = { today = "2026-12-22", people = family, me = family[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  local function one(r)
    local out = table.concat({ r.kind, r.title, r.date or "-", (r.time or "-") .. (r.time_to and ("-" .. r.time_to) or ""), r.person_name and r.person_name:match("^%S+") or "-" }, " | ")
    if r.with then out = out .. " with " .. r.with end
    for _, key in ipairs({ "wished", "may_be_gift", "whois", "repeats", "ends_on" }) do
      if r[key] then out = out .. " " .. key .. (type(r[key]) == "string" and "=" .. r[key] or "") end
    end
    return out
  end
  for text, want in pairs({
    ["headphones for Jonas"] = "gift_idea | headphones | - | - | Jonas wished",
    ["Lego set for Theo"] = "gift_idea | Lego set | - | - | Theo wished",
    ["book for Lena"] = "gift_idea | book | - | - | Lena wished",
    ["Buy present for Jonas"] = "todo | Buy present for Jonas | - | - | -",
    ["Buy a birthday present for Jonas"] = "todo | Buy a birthday present for Jonas | - | - | -",
    ["someone has to buy a present for Emma"] = "todo | buy a present for Emma | - | - | -",
    ["get present for Emma by Saturday"] = "todo | get present for Emma | 2026-12-26 | - | -",
    ["buy Lena a chalk bag"] = "todo | buy Lena a chalk bag | - | - | - may_be_gift",
    ["Christmas present Jonas: headphones"] = "gift_idea | headphones | - | - | Jonas wished",
    ["idea for Jonas: headphones"] = "gift_idea | headphones | - | - | Jonas wished",
    ["gift Jonas headphones"] = "gift_idea | headphones | - | - | Jonas wished",
    ["Mum eye clinic Monday 10:15"] = "event | Mum eye clinic | 2026-12-28 | 10:15 | - whois=Mum",
    ["call Mum"] = "todo | call Mum | - | - | - whois=Mum",
    ["present for Mum: scarf"] = "gift_idea | scarf | - | - | - whois=Mum",
    ["tacos Friday and pizza Saturday"] = "dinner | tacos | 2026-12-25 | - | - + dinner | pizza | 2026-12-26 | - | -",
    ["curry tonight, pancakes tomorrow"] = "dinner | curry | 2026-12-22 | - | - + dinner | pancakes | 2026-12-23 | - | -",
    ["Lena dentist, Theo haircut Wednesday 14:00"] = "event | Lena dentist | 2026-12-23 | 14:00 | Lena + event | Theo haircut | 2026-12-23 | 14:00 | Theo",
    ["Lena dentist Monday 9:00, Theo haircut Wednesday 14:00"] = "event | Lena dentist | 2026-12-28 | 09:00 | Lena + event | Theo haircut | 2026-12-23 | 14:00 | Theo",
    ["plumber Tuesday between 8 and 12"] = "event | plumber | 2026-12-29 | 08:00-12:00 | -",
    ["Theo football 7 to 8 on Thursday"] = "event | Theo football | 2026-12-24 | 07:00-08:00 | Theo",
    ["Theo football Thursday 7 to 8"] = "event | Theo football | 2026-12-24 | 07:00-08:00 | Theo",
    ["choir Thursday 19 to 21"] = "event | choir | 2026-12-24 | 19:00-21:00 | -",
    ["dentist tomorow 9:00"] = "event | dentist | 2026-12-23 | 09:00 | -",
    ["dentist wensday 9:00"] = "event | dentist | 2026-12-23 | 09:00 | -",
    ["dentist thurday 9:00"] = "event | dentist | 2026-12-24 | 09:00 | -",
    ["Theo needs a packed lunch tomorrow"] = "todo | Theo needs a packed lunch | 2026-12-23 | - | -",
    ["Theo needs gym shoes Friday"] = "todo | Theo needs gym shoes | 2026-12-25 | - | -",
    ["school closed 4 January"] = "event | school closed | 2027-01-04 | - | -",
    ["Helga here on Wednesday"] = "event | Helga here | 2026-12-23 | - | Helga",
    ["Lena sleepover at Emma's Saturday"] = "event | Lena sleepover at Emma's | 2026-12-26 | - | Lena",
    ["Lena math test Thursday"] = "event | Lena math test | 2026-12-24 | - | Lena",
    ["Dentist called, move Theo to Monday"] = "todo | Dentist called, move Theo to Monday | - | - | -",
    ["ran out of coffee"] = "shopping | coffee | - | - | -",
    ["milk is out"] = "shopping | milk | - | - | -",
    ["butter x2"] = "shopping | butter x2 | - | - | -",
    ["wrapping paper and tape"] = "shopping | wrapping paper, tape | - | - | -",
    ["I work late Thursday 18:00"] = "event | work late | 2026-12-24 | 18:00 | Mira",
    ["I am at the dentist Friday 9:00"] = "event | dentist | 2026-12-25 | 09:00 | Mira",
    ["Jonas and I theatre Saturday 20:00"] = "event | theatre | 2026-12-26 | 20:00 | Mira with Jonas",
    ["me and Jonas cinema Friday 20:00"] = "event | cinema | 2026-12-25 | 20:00 | Mira with Jonas",
    ["Rent first of every month"] = "todo | Rent | 2027-01-01 | - | - repeats=monthly",
    ["drive Lena to climbing 16:45"] = "event | drive Lena to climbing | 2026-12-22 | 16:45 | Lena",
    ["Oma picks Theo up tomorrow"] = "event | Oma picks Theo up | 2026-12-23 | - | Theo whois=Oma",
    ["Theo nursery trip 15 January bring wellies"] = "event | Theo nursery trip bring wellies | 2027-01-15 | - | Theo",
    ["Jonas on earlies next week"] = "event | Jonas on earlies | 2026-12-28 | - | Jonas ends_on=2027-01-03",
    ["Theo judo grading Saturday 10 to 12"] = "event | Theo judo grading | 2026-12-26 | 10:00-12:00 | Theo",
    ["scarf for Helga"] = "gift_idea | scarf | - | - | Helga wished",
    ["new climbing shoes for Lena"] = "todo | new climbing shoes for Lena | - | - | - may_be_gift",
    ["wool socks for Helga"] = "todo | wool socks for Helga | - | - | - may_be_gift",
    ["electrician Thursday between 9 and 1"] = "event | electrician | 2026-12-24 | 09:00-13:00 | -",
    ["heating engineer Monday 8 to 10"] = "event | heating engineer | 2026-12-28 | 08:00-10:00 | -",
    ["I'm at a conference 12 to 14 January"] = "event | conference | 2027-01-12 | - | Mira ends_on=2027-01-14",
    ["I'm away Friday"] = "event | away | 2026-12-25 | - | Mira",
    ["me and the kids at Helga's Sunday"] = "event | me and the kids at Helga's | 2026-12-27 | - | -",
    ["Helga arrives Friday and leaves Sunday"] = "event | Helga arrives and leaves Sunday | 2026-12-25 | - | Helga",
    ["Theo swimming Tuesday 16:00 and football Thursday 17:00"] = "event | Theo swimming | 2026-12-29 | 16:00 | Theo + event | Theo football | 2026-12-24 | 17:00 | Theo",
    ["tacos Mon, pizza Tue, lentil soup Wed, curry Thu, fish Fri"] = "dinner | tacos | 2026-12-28 | - | - + dinner | pizza | 2026-12-29 | - | - + dinner | lentil soup | 2026-12-30 | - | - + dinner | curry | 2026-12-31 | - | - + dinner | fish | 2027-01-01 | - | -",
    ["we are nearly out of cat litter"] = "shopping | cat litter | - | - | -",
    ["2 packs of nappies"] = "shopping | 2 packs of nappies | - | - | -",
    ["milk's gone"] = "shopping | milk | - | - | -",
    ["present for Emma's party Saturday"] = "todo | present for Emma's party | 2026-12-26 | - | -",
    ["get Theo a haircut"] = "todo | get Theo a haircut | - | - | -",
    ["Lena wants a hamster"] = "gift_idea | hamster | - | - | Lena wished",
    ["Mum's flight lands Friday 14:20"] = "event | Mum's flight lands | 2026-12-25 | 14:20 | - whois=Mum",
    ["choir moved to Wednesday"] = "event | choir moved | 2026-12-23 | - | -",
  }) do
    local r = read(text)
    local got = one(r)
    for _, line in ipairs(r.more or {}) do got = got .. " + " .. one(read(line, { single = true })) end
    eq(got, want, text)
  end
  truthy(read("Theo dentist Friday at half 4").hint:find("16:30", 1, true), "half 4 says how it was read")
  eq(read("Theo dentist Friday at half 4").time, "15:30", "half an hour before four")
  eq(#read("Lena dentist, Theo haircut Wednesday 14:00").more, 1, "two of them, each with a name of its own")
  eq(read("Lena dentist, Theo haircut Wednesday 14:00", { one = true }).more, nil, "unless she says that it is one")
  -- An event, and what is to do for it.
  for text, want in pairs({ ["Theo swimming tomorrow, pack towel"] = "event Theo swimming 2026-12-23 / pack towel (Theo swimming) 2026-12-23 nil", ["Lena test Tuesday, study Sunday"] = "event Lena test 2026-12-29 / study (Lena test) 2026-12-27 4",
    ["parents evening 14.1. 19:00, ask babysitter"] = "event parents evening 2027-01-14 / ask babysitter (parents evening) nil nil" }) do
    local both = read(text)
    local job = both.more[1]
    eq(both.kind .. " " .. both.title .. " " .. both.date .. " / " .. job.title .. " " .. tostring(job.date) .. " " .. tostring(job.person_id), want, text)
  end
  -- Everybody who is picked up, and who does it.
  for text, want in pairs({ ["Mira picks up Theo and Lena on Monday 15:30"] = "Theo Example: Mira, Lena", ["pick up Lena and Theo Friday 15:00"] = "Lena Example: Theo", ["Helga takes Theo and Lena to the zoo Saturday"] = "Theo Example: Helga, Lena" }) do
    local all = read(text)
    eq(all.person_name .. ": " .. tostring(all.with), want, text)
  end
  -- A week or a month is no day.
  eq(#read("parents' evening next week").vague.days .. read("parents' evening next week").date, "42026-12-28", "on Monday, and it asks")
  eq(read("movie this weekend").vague.days[1], "2026-12-27", "or on Sunday")
  local month = read("parents evening in January")
  eq(month.kind .. " " .. month.title .. " " .. tostring(month.date), "todo parents evening in January nil", "no day is made up")
  eq(read("parents evening 5 January").date, "2027-01-05", "one that is said is taken")
  for text, want in pairs({ ["Theo dentist on the fifteenth of January at ten o'clock"] = "event 2027-01-15 10:00 Theo dentist", ["return shoes within 2 weeks"] = "todo 2027-01-05 nil return shoes", ["on the 28th return parcel"] = "todo 2026-12-28 nil return parcel",
    ["order school lunches for January"] = "todo 2027-01-01 nil order school lunches for January", ["Theo cut his knee at school"] = "memory 2026-12-22 nil Theo cut his knee at school",
    ["Lena read a whole book in one day"] = "memory 2026-12-22 nil Lena read a whole book in one day", ["Theo (at breakfast): are eggs sad?"] = "memory 2026-12-22 nil Theo (at breakfast): are eggs sad?",
    ["Lena's friend Emma is vegetarian"] = "note nil nil Lena's friend Emma is vegetarian" }) do
    local got = read(text)
    eq(got.kind .. " " .. tostring(got.date) .. " " .. tostring(got.time) .. " " .. got.title, want, text)
  end
  eq(read("fish fingers", { day = "2026-12-25" }).kind, "dinner", "under a day")

  -- Short lines about somebody (src/19-whereto.lua).
  for text, want in pairs({
    ["Theo to Ben's after school Monday"] = "event | Theo to Ben's after school | 2026-12-28 | - | Theo", ["Lena to Mia's Friday 15:00-18:00"] = "event | Lena to Mia's | 2026-12-25 | 15:00 | Lena",
    ["Theo goes to Ben's on Monday"] = "event | Theo goes to Ben's | 2026-12-28 | - | Theo", ["Theo to tidy his room Saturday"] = "todo | tidy his room | 2026-12-26 | - | Theo",
    ["Theo to bed early"] = "todo | Theo to bed early | - | - | Theo", ["Ben to us on Friday"] = "event | Ben to us | 2026-12-25 | - | -", ["Mia over on Saturday"] = "event | Mia over | 2026-12-26 | - | -",
    ["Theo's friend Ben is sleeping over Saturday"] = "event | Theo's friend Ben is sleeping over | 2026-12-26 | - | Theo",
    ["Theo to Ben's Monday, Jonas picks him up 18:00"] = "event | Theo to Ben's | 2026-12-28 | - | Theo + event | Jonas picks up Theo | 2026-12-28 | 18:00 | Theo",
    ["Lena: head torch for Christmas"] = "gift_idea | head torch for Christmas | - | - | Lena", ["Theo's allergy: peanuts"] = "note | Theo is allergic to peanuts | - | - | Theo",
    ["Theo allergy test Friday"] = "event | Theo allergy test | 2026-12-25 | - | Theo", ["Lena's phone number 0176 1234567"] = "note | Lena's phone number 0176 1234567 | - | - | Lena",
    ["Theo's passport number C01X00T47"] = "note | Theo's passport number C01X00T47 | - | - | Theo", ["Theo weighs 21 kilos"] = "note | Theo weighs 21 kilos | - | - | Theo",
    ["who can take Lena on Thursday"] = "todo | who can take Lena | 2026-12-24 | - | -", ["text Emma's mum re Saturday"] = "todo | text Emma's mum about Saturday | - | - | -",
    ["Theo dentist fri 330pm"] = "event | Theo dentist | 2026-12-25 | 15:30 | Theo", ["Helga can't on Wednesday"] = "event | Helga can't | 2026-12-23 | - | Helga",
    ["met the new neighbours, very friendly"] = "memory | met the new neighbours, very friendly | 2026-12-22 | - | -", ["back from the lake, all happy"] = "memory | back from the lake, all happy | 2026-12-22 | - | -",
    ["nice cheese, wine"] = "shopping | nice cheese, wine | - | - | -", ["visit Helga Sunday"] = "event | visit Helga | 2026-12-27 | - | Helga", ["see Helga tomorrow"] = "event | see Helga | 2026-12-23 | - | Helga",
    ["Theo has to be picked up at 12 on Friday"] = "event | pick up Theo | 2026-12-25 | 12:00 | Theo", ["Uncle Peter arrives Tuesday 14:30 train station"] = "event | Uncle Peter arrives, train station | 2026-12-29 | 14:30 | -",
    ["Jonas in the office Thursday"] = "event | Jonas in the office | 2026-12-24 | - | Jonas", ["wifi guest network Blumenwiese"] = "note | wifi guest network Blumenwiese | - | - | -",
    ["descale the kettle every 3 months, last done 1 October"] = "todo | descale the kettle | 2027-01-01 | - | -", ["vacuum every week, last done on Saturday"] = "todo | vacuum | 2026-12-26 | - | -", ["change filter every 3 months (last done 1 June)"] = "todo | change filter | 2026-12-22 | - | -",
    ["judo Theo Tuesday 17-18h every week from 5 January to 30 June"] = "event | judo Theo | 2027-01-05 | 17:00 | Theo", ["change towels every sunday, lena theo in turn"] = "todo | change towels | 2026-12-27 | - | Lena", ["football every tuesday april to october"] = "event | football | 2027-04-06 | - | -", ["swimming lessons jan to june every tuesday 16:00"] = "event | swimming lessons | 2027-01-05 | 16:00 | -",
    ["descale the kettle every 6 weeks after the last time"] = "todo | descale the kettle | 2026-12-22 | - | -", ["Theo's packed lunch every school day"] = "todo | Theo's packed lunch | 2026-12-22 | - | -", ["Theo brushes his teeth every day"] = "todo | Theo brushes his teeth | 2026-12-22 | - | Theo",
    ["rubbish every monday, recycling every other tuesday"] = "todo | rubbish | 2026-12-28 | - | - + todo | recycling | 2026-12-22 | - | -", ["paint the fence on friday this week"] = "todo | paint the fence | 2026-12-25 | - | -",
    ["take pill every day at 8 and 20"] = "todo | take pill | 2026-12-22 | 08:00 | - + todo | take pill | 2026-12-22 | 20:00 | -", ["dentist check twice a year"] = "todo | dentist check | 2026-12-22 | - | -",
    ["Lena asked me to sign her test"] = "todo | sign her test (Lena asked) | - | - | -", ["Theo asked for new gloves"] = "todo | Theo needs new gloves | - | - | -", ["Theo asked if fish get thirsty"] = "memory | Theo asked if fish get thirsty | 2026-12-22 | - | Theo",
    ["swimming saturday 10, lunch with Anna 13:00"] = "event | swimming | 2026-12-26 | 10:00 | - + event | lunch with Anna | 2026-12-26 | 13:00 | -", ["work from home thursday"] = "event | work from home | 2026-12-24 | - | -",
    ["Theo has to bring 5 euros tomorrow"] = "todo | Theo has to bring 5 euros | 2026-12-23 | - | -", ["dentist theo 1530 tomorrow"] = "event | dentist theo | 2026-12-23 | 15:30 | Theo",
    ["Theo is at Emil's on Thursday"] = "event | Theo is at Emil's | 2026-12-24 | - | Theo", ["Theo goes home with Emil on Thursday"] = "event | Theo goes home with Emil | 2026-12-24 | - | Theo",
    ["Anna comes for lunch tomorrow"] = "event | Anna comes for lunch | 2026-12-23 | - | -", ["Lena eats at Anna's tomorrow"] = "event | Lena eats at Anna's | 2026-12-23 | - | Lena",
    ["Theo ill, call school"] = "event | Theo ill | 2026-12-22 | - | Theo + todo | call school (Theo ill) | 2026-12-22 | - | -", ["Jonas has Friday off"] = "event | Jonas off | 2026-12-25 | - | Jonas",
    ["passport photos next week"] = "todo | passport photos | 2027-01-01 | - | -", ["service the boiler in February"] = "todo | service the boiler | 2027-02-28 | - | -",
    ["Jonas N Wed"] = "event | Jonas night shift | 2026-12-23 | - | Jonas", ["Jonas Tuesday 6-14"] = "event | work shift | 2026-12-29 | 06:00 | Jonas",
    ["New Year's Eve party at the Millers 31 Dec 19:00"] = "event | New Year's Eve party at the Millers | 2026-12-31 | 19:00 | -",
    ["call the plumber and Theo has a dentist appointment on Friday"] = "todo | call the plumber | - | - | - + event | Theo has a dentist appointment | 2026-12-25 | - | Theo",
  }) do
    local got = {}
    local first = read(text)
    for _, part in ipairs({ first, unpack(first.more or {}) }) do
      part = type(part) == "table" and part or read(part, { single = true })
      got[#got + 1] = table.concat({ part.kind, part.title, part.date or "-", part.time or "-", part.person_name and part.person_name:match("^%S+") or "-" }, " | ")
    end
    eq(table.concat(got, " + "), want, text)
  end
  local slip = FH.capture.message("Dear parents, on Thursday 14 January from 8:30 to 12:00 the first grade visits the fire station. Please pack a lunch. Return the slip by 8 January.", {}, "2026-12-22")
  eq(slip.line .. " / " .. slip.bring .. " / " .. slip.job, "on Thursday 14 January from 8:30 to 12:00 the first grade visits the fire station / a lunch / Return the slip by 8 January", "its first sentence is the name")
  for _, today in ipairs({ "2026-12-21", "2026-12-23", "2026-12-24", "2026-12-27" }) do
    local nights = FH.capture.parse("Jonas early Mon, late Tue, nights Wed Thu", { today = today, people = { { id = 6, name = "Jonas Example", short = "Jonas", role = "parent" } } }).more[2]
    local last = FH.capture.parse(nights, { today = today, people = { { id = 6, name = "Jonas Example", short = "Jonas", role = "parent" } }, single = true })
    eq(last.date .. " " .. table.concat(last.also or {}, " "), "2026-12-30 2026-12-31", "both nights, typed on " .. today)
  end
  local under = FH.capture.parse("birthday party at Max 14-17, buy a present", { today = "2026-12-22", people = PEOPLE, day = "2026-12-27" })
  eq(under.title .. " " .. under.date .. " " .. under.more[1].title .. " " .. under.more[1].date, "birthday party at Max 2026-12-27 buy a present (birthday party at Max) 2026-12-26", "under a day as well")
  local both = read("Lena climbing Monday, orchestra Tuesday")
  eq(both.title .. " " .. both.date .. " / " .. both.more[1].title .. " " .. both.more[1].date .. " " .. both.more[1].person_name:match("^%S+"), "Lena climbing 2026-12-28 / orchestra 2026-12-29 Lena", "each has its day, and both are hers")
  eq(read("Theo football Saturday 14:00 and birthday party Sunday 15:00").more[1], "Theo birthday party Sunday 15:00", "the second is his as well")
  local meal = read("lasagne Monday, buy mince")
  eq(meal.kind .. " " .. meal.title .. " " .. meal.date .. " " .. meal.more[1].kind .. " " .. meal.more[1].items[1], "dinner lasagne 2026-12-28 shopping mince", "a dinner, and what is missing for it")
  truthy(read("Jonas could you get bread on the way home").hint:find("Jonas", 1, true), "who buys it is not noted, and it says so")
  local shop = read("we need milk and eggs and Theo needs new gym shoes")
  eq(table.concat(shop.items, "+") .. " " .. shop.job, "milk+eggs Theo needs new gym shoes", "the second sentence is not sold")
  for text, word in pairs({ ["Theo dentist Friday 25:00"] = "25:00", ["return the parcel tomorrow before 6"] = "before 6", ["Theo dentist Freitag"] = "Freitag" }) do
    truthy((read(text).hint or ""):find(word, 1, true), "what looks like a time or a day is said: " .. text)
  end
  for _, text in ipairs({ "fish and chips Friday", "Jonas and Lena clean the bikes Saturday", "choir Thursday and then home",
    "Helga arrives Friday and leaves Sunday", "pick up Theo and Lena Friday", "milk, bread, eggs", "Memory: Monday lake and Tuesday woods", "swimming every Monday and Wednesday 16:00" }) do
    eq(read(text).more, nil, "one thing: " .. text)
  end
  for _, text in ipairs({ "sundry shopping", "strawberry sundae" }) do eq(read(text).title:lower(), text, "no slip: " .. text) end
  for text, want in pairs({
    ["no milk"] = "shopping | milk | - | - | -", ["Theo: judo Monday, chess Wednesday"] = "todo | judo | 2026-12-28 | - | Theo + todo | chess | 2026-12-23 | - | Theo",
    ["pick up Theo half 4"] = "event | pick up Theo | 2026-12-22 | 15:30 | Theo", ["I need a haircut Friday"] = "todo | I need a haircut | 2026-12-25 | - | Mira",
    ["ring Helga about Sunday"] = "todo | ring Helga about Sunday | - | - | -", ["buy a book for the school trip"] = "shopping | a book for the school trip | - | - | -",
    ["the cat is out"] = "todo | the cat is out | - | - | -", ["no swimming until March"] = "todo | no swimming until March | - | - | -",
    ["dentist Friday 9:00 and then school"] = "event | dentist and then school | 2026-12-25 | 09:00 | -", ["wrap present for Lena"] = "todo | wrap present for Lena | - | - | -",
    ["test the smoke alarm Saturday"] = "todo | test the smoke alarm | 2026-12-26 | - | -", ["soup Monday and bread"] = "dinner | soup and bread | 2026-12-28 | - | -",
    ["fish and chips Friday and pizza Saturday"] = "dinner | fish and chips | 2026-12-25 | - | - + dinner | pizza | 2026-12-26 | - | -",
    ["gift ideas for Lena"] = "todo | gift ideas for Lena | - | - | -", ["get Lena a bus pass"] = "todo | get Lena a bus pass | - | - | -",
    ["tidy the cellar Saturday and the attic Sunday"] = "todo | tidy the cellar and the attic Sunday | 2026-12-26 | - | -",
    ["Thursday 7 to 8 parents evening"] = "event | parents evening | 2026-12-24 | 19:00-20:00 | -",
  }) do
    local r = read(text)
    local got = one(r)
    for _, line in ipairs(r.more or {}) do got = got .. " + " .. one(read(line, { single = true })) end
    eq(got, want, text)
  end
  eq((read("Friday from 9 until noon plumber").hint or ""):find("from 9 until noon", 1, true) ~= nil, true, "a time that is not read is said")
  family[2].role = "partner"
  eq(read("bike repair for Jonas").person_id, nil, "what is for a grown-up may be anybody's job")
  eq(read("cough syrup for Jonas").kind, "shopping", "his medicine is from the shop")
  eq(read("swimming bag for Theo").person_id, nil, "and what a child needs is not the child's job")

  -- A weekday that is typed beats the day that was tapped.
  for text, want in pairs({
    ["violin every Friday 15:00"] = "2027-01-08 weekly Fridays, so from Fri 8 Jan.", ["violin on Fridays 15:00"] = "2027-01-08 weekly Fridays, so from Fri 8 Jan.",
    ["violin every other Friday 15:00"] = "2027-01-08 biweekly Fridays, so from Fri 8 Jan.", ["swimming every Saturday until March"] = "2027-01-09 weekly Saturdays, so from Sat 9 Jan.",
    ["choir every Mon and Thu 18:00"] = "2027-01-07+2027-01-11 weekly It starts on Thu 7 Jan.", ["violin every Tuesday 15:00"] = "2027-01-05 weekly nil", ["violin every day 15:00"] = "2027-01-05 daily nil",
    ["rent every 1st"] = "2027-02-01 monthly It starts on Mon 1 Feb.", ["violin on Friday"] = "2027-01-08 nil nil",
  }) do
    local r = read(text, { day = "2027-01-05" })
    eq(r.date .. (r.also and "+" .. table.concat(r.also, "+") or "") .. " " .. tostring(r.repeats) .. " " .. tostring(r.hint), want, "under Tuesday 5 January: " .. text)
  end
  eq(read("school run Mon-Fri 7:45", { day = "2027-01-05" }).ends_on, "2027-01-08", "the days of that week")
  for text, want in pairs({ ["pay rent every 1st"] = "pay rent 2027-01-01 monthly", ["pay rent every 15th"] = "pay rent 2027-01-15 monthly", ["pay rent every 15th of the month"] = "pay rent 2027-01-15 monthly",
    ["bins every 2nd Wednesday"] = "bins 2026-12-23 biweekly", ["boiler every 1st October"] = "boiler 2027-10-01 yearly", ["clean every 3rd day"] = "clean 2026-12-22 third_day" }) do
    local r = read(text)
    eq(r.title .. " " .. r.date .. " " .. r.repeats, want, text)
  end
  truthy(read("kita Mon-Fri 7:45").hint:find("one entry over 5 days", 1, true), "a stretch with a time may be meant for every day")
  eq(read("school run Mon-Fri 7:45").repeats, "weekdays", "and the school run is")
  eq(read("holiday Mon-Fri").hint, nil, "without one it is a stretch")
  for _, text in ipairs({ "swimming every Tuesday 16:00 except holidays", "swimming every Tuesday except in the school holidays 16:00" }) do
    local r = read(text)
    eq(r.title .. " " .. r.time .. " " .. tostring(r.school_days) .. tostring(r.hint), "swimming 16:00 truenil", text)
  end
  eq(read("choir every Thursday 19:00 except 31 December").date, "2026-12-24", "the day it is left out is not the day it begins")
  family[5].role, family[5].called = "grandparent", { mum = true }
  eq(read("Mum eye clinic Monday 10:15").person_id, 5, "Mum is known now")
  eq(read("Oma picks Theo up tomorrow").with, "Helga", "and Oma is still Oma")
end

-- Lines of a hurried mother of two ---------------------------------------------------------------
do
  local home = { { id = 1, name = "Mira Example", role = "parent" }, { id = 2, name = "Jonas Example", role = "parent" }, { id = 3, name = "Theo Example", role = "child", birthday = "2019-05-05" },
    { id = 4, name = "Lena Example", role = "child", birthday = "2013-05-05" }, { id = 5, name = "Helga Example", role = "grandparent", called = { oma = true } } }
  local function read(text, more)
    local opts = { today = "2026-12-22", people = home, me = home[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  local function line(text)
    local r = read(text)
    local out = { r.kind, r.kind == "shopping" and table.concat(r.items, ", ") or r.title }
    local days = r.date
    for _, day in ipairs(r.also or {}) do days = days .. "+" .. day end
    if r.ends_on then days = days .. ".." .. r.ends_on end
    if days then out[#out + 1] = days end
    if r.time then out[#out + 1] = r.time end
    if r.repeats then out[#out + 1] = r.repeats end
    local who = r.person_name and r.person_name:match("^%S+") or nil
    if r.with then who = (who and who .. " + " or "") .. r.with end
    if who then out[#out + 1] = who end
    return table.concat(out, " | ")
  end
  for _, c in ipairs({
    -- "sat" and "sun" are days at an end of the line, and a verb and the weather within it
    { "jonas early shift sat", "event | jonas early shift | 2026-12-26 | Jonas" }, { "burgers sat", "dinner | burgers | 2026-12-26" },
    { "clean cellar sun", "todo | clean cellar | 2026-12-27" }, { "lena sleepover sat", "event | lena sleepover | 2026-12-26 | Lena" },
    { "helga here sat", "event | helga here | 2026-12-26 | Helga" }, { "Sat wash car", "todo | wash car | 2026-12-26" }, { "wash car sat.", "todo | wash car | 2026-12-26" },
    { "the cat sat on the sofa", "todo | the cat sat on the sofa" }, { "put the plants in the sun", "todo | put the plants in the sun" },
    { "26.12 wash car", "todo | wash car | 2026-12-26" }, { "sat 26.12 wash car", "todo | wash car | 2026-12-26" }, { "dentist fri 10.10", "event | dentist | 2026-12-25 | 10:10" },
    -- what is for a child is not the child's job
    { "peanut free snacks for theo's class friday", "todo | peanut free snacks for theo's class | 2026-12-25" },
    { "swimming bag + goggles for theo tomorrow", "todo | swimming bag + goggles for theo | 2026-12-23" }, { "toothpaste for Lena", "shopping | toothpaste for Lena" },
    { "gift for jonas parents", "todo | gift for jonas parents" }, { "don't forget theos gym shoes tomorrow", "todo | theos gym shoes | 2026-12-23" },
    -- proud moments
    { "Lena led her first 6a today!!!", "memory | Lena led her first 6a today!!! | 2026-12-22 | Lena" }, { "so proud of lena today", "memory | so proud of lena today | 2026-12-22 | Lena" },
    { "theo cooked pancakes himself", "memory | theo cooked pancakes himself | 2026-12-22 | Theo" }, { "Theo's first swimming badge", "memory | Theo's first swimming badge | 2026-12-22 | Theo" },
    { "theo first day without training wheels", "memory | theo first day without training wheels | 2026-12-22 | Theo" },
    -- the shop
    { "ibuprofen", "shopping | ibuprofen" }, { "new toothbrushes", "shopping | new toothbrushes" }, { "more cat litter", "shopping | cat litter" }, { "washing up liquid", "shopping | washing up liquid" },
    { "batteries AA x8", "shopping | batteries AA x8" }, { "mince", "shopping | mince" }, { "Bananas \240\159\141\140 and apples", "shopping | Bananas \240\159\141\140, apples" },
    { "nappies wipes and calpol", "shopping | nappies, wipes, calpol" }, { "eggs milk butter jam", "shopping | eggs, milk, butter, jam" }, { "toothpaste + shampoo", "shopping | toothpaste, shampoo" },
    { "Milch und Eier", "shopping | Milch, Eier" }, { "toilet paper!!", "shopping | toilet paper" }, { "cheese for lasagne wed", "shopping | cheese for lasagne wed" },
    { "lasagne wed", "dinner | lasagne | 2026-12-23" }, { "fish fingers tomorrow", "dinner | fish fingers | 2026-12-23" },
    { "jonas would love that coffee grinder", "gift_idea | coffee grinder | Jonas" },
    -- who and when
    { "theo + lena swimming sat 10", "event | theo and lena swimming | 2026-12-26 | 10:00 | Theo + Lena" }, { "theo 38.5 fever since this morning", "event | theo 38.5 fever since this morning | 2026-12-22 | Theo" },
    { "lena sick", "event | lena sick | 2026-12-22 | Lena" }, { "theo off school until thursday", "event | theo off school | 2026-12-22..2026-12-24 | Theo" },
    { "book the lake cabin before new year", "todo | book the lake cabin | 2026-12-31" }, { "hand in form before 7 jan", "todo | hand in form | 2027-01-06" }, { "hand in form by 7 jan", "todo | hand in form | 2027-01-07" },
    { "new year's eve at the bergers", "event | new year's eve at the bergers | 2026-12-31" }, { "family dinner at helga's sunday 13:00", "event | family dinner at helga's | 2026-12-27 | 13:00 | all of us" },
    { "kids to helga's saturday", "event | kids to helga's | 2026-12-26 | Theo + Lena" }, { "we visit bergers new years day", "event | visit bergers | 2027-01-01 | all of us" },
    { "everyone to lake sunday", "event | everyone to lake | 2026-12-27 | all of us" }, { "brunch sun 11 at helgas", "event | brunch at helgas | 2026-12-27 | 11:00" },
    -- repeats: a name behind two weekdays, a date it begins from, rhythms
    { "football training every Mon and Wed 17:00 Lena", "event | football training | 2026-12-23+2026-12-28 | 17:00 | weekly | Lena" },
    { "swimming every Mon and Thu 15:00 Theo", "event | swimming | 2026-12-24+2026-12-28 | 15:00 | weekly | Theo" },
    { "Lena climbing every Wed 17:00 from 7 January", "event | Lena climbing | 2027-01-13 | 17:00 | weekly | Lena" }, { "Theo judo every Tue from 14 January 16:00", "event | Theo judo | 2027-01-19 | 16:00 | weekly | Theo" },
    { "Theo judo every Thu from 14 January 16:00", "event | Theo judo | 2027-01-14 | 16:00 | weekly | Theo" }, { "judo every Tue and Thu from 13 January 16:00", "event | judo | 2027-01-14+2027-01-19 | 16:00 | weekly" },
    { "clean oven once a week", "todo | clean oven | 2026-12-22 | weekly" }, { "pay rent end of every month", "todo | pay rent | 2026-12-31 | monthly" },
    { "pay rent on the last day of every month", "todo | pay rent | 2026-12-31 | monthly" }, { "swim on weekends", "todo | swim | 2026-12-26+2026-12-27 | weekly" },
    { "piano lena every other thu 16", "event | piano lena | 2026-12-24 | 16:00 | biweekly | Lena" },
    { "choir practise tue 19:00-21:00 every week", "event | choir practise | 2026-12-22 | 19:00 | weekly" }, { "choir every tue 19:00", "event | choir | 2026-12-22 | 19:00 | weekly" },
    { "choir every week from tue 19:00", "event | choir | 2026-12-29 | 19:00 | weekly" },
    { "Theo judo Mondays and Fridays 15:00-16:00 from 11 January", "event | Theo judo | 2027-01-11+2027-01-15 | 15:00 | weekly | Theo" },
    { "Theo judo every Monday and Friday 15:00-16:00 from 12 January", "event | Theo judo | 2027-01-15+2027-01-18 | 15:00 | weekly | Theo" },
    -- lists of dates
    { "Jonas late shift 28, 29 and 30 Dec 13:30", "event | Jonas late shift | 2026-12-28..2026-12-30 | 13:30 | Jonas" }, { "early shift 28 and 30 Dec 6:00", "event | early shift | 2026-12-28+2026-12-30 | 06:00" },
    { "early shift 4, 5 and 7 January 6:00", "event | early shift | 2027-01-04+2027-01-05+2027-01-07 | 06:00" }, { "early shift 4.1., 5.1. und 7.1. 6:00", "event | early shift | 2027-01-04+2027-01-05+2027-01-07 | 06:00" },
    { "early shift 4 Jan, 5 Jan and 7 Jan 6:00", "event | early shift | 2027-01-04+2027-01-05+2027-01-07 | 06:00" }, { "late shift 28/29/30 dec", "event | late shift | 2026-12-28..2026-12-30" },
    { "late shift 30, 31 dec and 1 jan 13:30", "event | late shift | 2026-12-30+2026-12-31+2027-01-01 | 13:30" }, { "football theo mon + wed 17", "event | football theo | 2026-12-23+2026-12-28 | 17:00 | Theo" },
    -- who comes along is no part of the name when it stands behind the time
    { "Playdate with Emil 15:00 with Mira", "event | Playdate with Emil | 2026-12-22 | 15:00 | Mira" }, { "lunch with Helga Friday 12:30", "event | lunch with Helga | 2026-12-25 | 12:30 | Helga + Mira" },
    -- a bare hour
    { "sun swimming with kids 11", "event | swimming with kids | 2026-12-27 | 11:00" }, { "sat 9 dentist", "event | dentist | 2026-12-26 | 09:00" }, { "sat buy batteries 4", "todo | buy batteries 4 | 2026-12-26" },
    { "bbq bergers sat 16 bring salad", "event | bbq bergers bring salad | 2026-12-26 | 16:00" }, { "theo ate broccoli!!", "memory | theo ate broccoli!! | 2026-12-22 | Theo" },
    { "theo first time on a horse", "memory | theo first time on a horse | 2026-12-22 | Theo" }, { "eggs milk butter for pancakes sat", "shopping | eggs, milk, butter for pancakes sat" },
    { "Office Mira every Monday and Thursday", "event | Office Mira | 2026-12-24+2026-12-28 | weekly | Mira" }, { "clean the office every Friday", "todo | clean the office | 2026-12-25 | weekly" },
    { "Friday we eat pasta", "dinner | pasta | 2026-12-25" }, { "we are having curry tomorrow", "dinner | curry | 2026-12-23" }, { "we're having pizza Friday", "dinner | pizza | 2026-12-25" },
    { "we are having curry with Helga Friday 18:00", "event | having curry with Helga | 2026-12-25 | 18:00 | all of us" },
    -- facts
    { "theo allergic to cashews too", "note | theo allergic to cashews too | Theo" }, { "paediatrician number 030 12345", "note | paediatrician number 030 12345" },
    { "theo's teacher is called frau lindner", "note | theo's teacher is called frau lindner | Theo" }, { "theo jacket size 122", "note | theo jacket size 122 | Theo" },
    { "wifi password for the lake is oak-tree-9", "note | wifi password for the lake is oak-tree-9" }, { "locker code lena 4711", "note | locker code lena 4711 | Lena" },
    { "change wifi password", "todo | change wifi password" }, { "call 030 12345", "todo | call 030 12345" }, { "new jacket for theo size 122", "todo | new jacket for theo size 122" },
  }) do eq(line(c[1]), c[2], c[1]) end
  eq(#read("violin daily except Sunday").also .. #read("hoover every day but Sunday").also, "55", "six days a week are six days")
  for text, want in pairs({ ["descale kettle every 5 months"] = "every 5 months", ["tetanus every 10 years"] = "every 10 years", ["call helga twice a week"] = "Which days?", ["smoke alarm test twice a month"] = "cannot repeat \226\128\156twice a month", ["swimming every Tuesday except public holidays"] = "The hub knows no public holidays" }) do
    truthy((read(text).hint or ""):find(want, 1, true), "a rhythm that is not kept is said: " .. text)
  end
  for _, text in ipairs({ "descale kettle every 5 months", "tetanus every 10 years", "call helga twice a week", "haircut every few weeks" }) do eq(read(text).unread, "repeats", "and Repeats opens: " .. text) end
  eq(read("water the plants every 3 days from 17 December").hint, "Thu 17 Dec is over, so it starts on Wed 23 Dec.", "a start that is over is said")
  eq(select(1, FH.capture.recipe("recipe: pancakes: 3 eggs, 200 g flour")), "pancakes", "with a colon as well")
  eq(read("swimming sat with helga").maybe_day, "2026-12-26", "in the middle it may be the day")
  eq(read("swimming sat with helga", { sure = "1" }).date, "2026-12-26", "and is when she says so")
  eq(read("the cat sat on the sofa").maybe_day, nil, "but not here")
  eq(read("milk and call the plumber").job, "call the plumber", "a thing and a job")
  local place = read("theo allergic to cashews too").place
  eq(place.person_id .. place.field .. place.value, "3allergiescashews", "where it fits on his page")
  eq(read("lena shoe size 36").place.field .. read("lena shoe size 36").place.value, "shoe36", "a shoe size")
  eq(read("theo's doctor 030 123456").place, nil, "the doctor's number is not his")
  truthy(read("wifi password is sunflower42").hint:find("Everybody", 1, true), "a password is told who can read it")
end

-- Round 15: how she types with one thumb. Every line here was read wrong once.
do
  local home = { { id = 1, name = "Mira Example", role = "parent", home = true, birthday = "1984-03-03" }, { id = 2, name = "Jonas Example", role = "parent", home = true, birthday = "1983-12-31" }, { id = 3, name = "Theo Example", role = "child", home = true, birthday = "2019-05-05" },
    { id = 4, name = "Lena Example", role = "child", home = true, birthday = "2013-05-05" }, { id = 5, name = "Helga Example", role = "grandparent", birthday = "1950-05-05", called = { oma = true } } }
  local function read(text, more)
    local opts = { today = "2026-12-22", people = home, me = home[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  local function line(text)
    local r = read(text)
    local out = { r.kind, r.kind == "shopping" and table.concat(r.items, ", ") or r.title }
    local days = r.date
    for _, day in ipairs(r.also or {}) do days = days .. "+" .. day end
    if r.ends_on then days = days .. ".." .. r.ends_on end
    out[#out + 1] = days
    out[#out + 1] = r.time
    out[#out + 1] = r.repeats
    local who = r.person_name and r.person_name:match("^%S+") or nil
    if r.with then who = (who and who .. " + " or "") .. r.with end
    out[#out + 1] = who
    return table.concat(out, " | ") .. (r.more and " + " .. table.concat(r.more, " + ") or "") .. (r.job and " + " .. r.job or "")
  end
  for _, c in ipairs({
    { "drs lena weds 4pm", "event | drs lena | 2026-12-23 | 16:00 | Lena" }, { "drs lena tmr 4pm", "event | drs lena | 2026-12-23 | 16:00 | Lena" }, { "dentist tmw 9", "event | dentist | 2026-12-23 | 09:00" },
    { "theo football sats 10", "event | theo football | 2026-12-26 | 10:00 | weekly | Theo" }, { "judo mons 16", "event | judo | 2026-12-28 | 16:00 | weekly" }, { "dentist 2moro 10:00", "event | dentist | 2026-12-23 | 10:00" },
    { "dentist wedn 4pm", "event | dentist | 2026-12-23 | 16:00" }, { "call helga tdy", "todo | call helga | 2026-12-22" }, { "film 2nite 8", "event | film | 2026-12-22 | 20:00" },
    { "dentist wdnsday 4pm", "todo | dentist wdnsday 4pm" }, { "dinner lasagne thu", "dinner | lasagne | 2026-12-24" }, { "dinner pizza fri", "dinner | pizza | 2026-12-25" },
    { "dinner pasta tomorrow", "dinner | pasta | 2026-12-23" }, { "dinner pizza", "dinner | pizza | 2026-12-22" }, { "tea fish fingers wed", "dinner | fish fingers | 2026-12-23" }, { "supper soup", "dinner | soup | 2026-12-22" },
    { "jonas nights next week", "event | jonas nights | 2026-12-28..2027-01-03 | Jonas" }, { "helga here next week", "event | helga here | 2026-12-28..2027-01-03 | Helga" },
    { "theo at camp next week", "event | theo at camp | 2026-12-28..2027-01-03 | Theo" }, { "jonas nights this weekend", "event | jonas nights | 2026-12-26..2026-12-27 | Jonas" },
    { "jonas late mon tue wed", "event | jonas late | 2026-12-28+2026-12-29+2026-12-30 | Jonas" }, { "haircut sat 11 jonas", "event | haircut | 2026-12-26 | 11:00 | Jonas" },
    { "dentist fri 3 theo", "event | dentist | 2026-12-25 | 15:00 | Theo" }, { "theo party sat 14-16h", "event | theo party | 2026-12-26 | 14:00 | Theo" },
    { "elternabend 14.1. 19 uhr", "event | elternabend | 2027-01-14 | 19:00" }, { "jonas call plumber tmr", "todo | call plumber | 2026-12-23 | Jonas" }, { "jonas can you get milk", "shopping | milk" },
    { "mira says call the bank", "todo | call the bank" }, { "jonas could you please call the plumber", "todo | call the plumber | Jonas" }, { "were out of dishwasher tablets", "shopping | dishwasher tablets" },
    { "pls get bananas", "shopping | bananas" }, { "hoover bags", "shopping | hoover bags" }, { "light bulbs e27", "shopping | light bulbs e27" }, { "milk?", "shopping | milk" },
    { "haha theo called the vacuum a floor elephant", "memory | haha theo called the vacuum a floor elephant | 2026-12-22 | Theo" },
    { "theo first word read alone today: \"bus\"", "memory | theo first word read alone today: \"bus\" | 2026-12-22 | Theo" },
    { "theo reads his first book on his own!", "memory | theo reads his first book on his own! | 2026-12-22 | Theo" }, { "jonas's ward 4B ext 221", "note | jonas's ward 4B ext 221 | Jonas" },
    { "theo blood type a+", "note | theo blood type a+ | Theo" }, { "theo 118cm", "note | theo 118cm | Theo" }, { "Dentist called, new appointment 14 January at 9", "event | Dentist called, new appointment | 2027-01-14 | 09:00" },
    { "theo off school next week", "event | theo off school | 2026-12-28..2027-01-01 | Theo" }, { "theo sick this week", "event | theo sick | 2026-12-22..2026-12-27 | Theo" },
    { "no school next week", "event | no school | 2026-12-28..2027-01-01" }, { "helga away next weekend", "event | helga away | 2027-01-02..2027-01-03 | Helga" },
    { "helga in berlin next week", "event | helga in berlin | 2026-12-28..2027-01-03 | Helga" }, { "jonas early thu fri", "event | jonas early | 2026-12-24+2026-12-25 | Jonas" },
    { "early shift jonas next week", "event | early shift jonas | 2026-12-28..2027-01-03 | Jonas" }, { "jonas off next week", "event | jonas off | 2026-12-28..2027-01-03 | Jonas" },
    { "jonas on call this weekend", "event | jonas on call | 2026-12-26..2026-12-27 | Jonas" }, { "jonas nights all week", "event | jonas nights | 2026-12-22..2026-12-27 | Jonas" },
    { "oma visiting next week", "event | oma visiting | 2026-12-28..2027-01-03 | Helga" }, { "lena climbing camp next week", "event | lena climbing camp | 2026-12-28..2027-01-03 | Lena" },
    { "school closed next week", "event | school closed | 2026-12-28..2027-01-01" }, { "holidays next week", "event | holidays | 2026-12-28..2027-01-03" },
    { "jonas late next week", "event | jonas late | 2026-12-28..2027-01-03 | Jonas" }, { "lena late tmr", "event | lena late | 2026-12-23 | Lena" },
    { "jonas nights sat sun", "event | jonas nights | 2026-12-26+2026-12-27 | Jonas" }, { "lena at oma's this weekend", "event | lena at oma's | 2026-12-26..2026-12-27 | Lena" }, { "zoo next weekend", "event | zoo | 2027-01-02" },
    { "Theo dentist appointment on Friday the 15th of January at half past three", "event | Theo dentist appointment | 2027-01-15 | 15:30 | Theo" }, { "Thursday the 7th parents evening 7pm", "event | parents evening | 2027-01-07 | 19:00" },
    { "Theo trip money by Friday the 8th", "todo | Theo trip money | 2027-01-08" }, { "dentist fri the 25th", "event | dentist | 2026-12-25" }, { "swimming monday the 4th", "event | swimming | 2027-01-04" },
    { "Saturday 9 january emma birthday party 14:00", "event | emma birthday party | 2027-01-09 | 14:00" }, { "Friday 8 january theo dentist 9:00", "event | theo dentist | 2027-01-08 | 09:00 | Theo" },
    { "Friday 2nd class starts", "event | 2nd class starts | 2026-12-25" }, { "Theo's teacher said they need egg cartons by Monday", "todo | Theo's teacher said they need egg cartons | 2026-12-28" },
    { "Lena says training is at 6 tomorrow", "event | training | 2026-12-23 | 18:00" }, { "Theo says he wants to marry the bus driver tomorrow", "memory | Theo says he wants to marry the bus driver tomorrow | 2026-12-22 | Theo" },
    { "Jonas free on Monday", "event | Jonas off | 2026-12-28 | Jonas" }, { "call the school tomorrow.", "todo | call the school | 2026-12-23" },
    { "class trip lena friday 8:00, back at 15:00", "event | class trip lena | 2026-12-25 | 08:00 | Lena" }, { "milk, bread, theo's yoghurt", "shopping | milk, bread, theo's yoghurt" },
    { "School trip tuesday 12 january, bring a packed lunch, back by 3pm", "event | School trip, bring a packed lunch, back by 3pm | 2027-01-12" }, { "half past 3 lena pick up", "event | pick up lena | 2026-12-22 | 15:30 | Lena" },
    { "jonas free 2 january", "event | jonas off | 2027-01-02 | Jonas" }, { "buy tickets for the zoo", "todo | buy tickets for the zoo" },
    { "theo football friday 4pm helga drives", "event | theo football | 2026-12-25 | 16:00 | Theo + Helga" }, { "theo football friday 4pm, Jonas takes him", "event | theo football | 2026-12-25 | 16:00 | Theo + Jonas" },
    { "theo football friday 4pm (jonas)", "event | theo football | 2026-12-25 | 16:00 | Theo + Jonas" }, { "theo piano 4.30pm tomorrow til 5", "event | theo piano | 2026-12-23 | 16:30 | Theo" },
    { "cinema friday 20:15 mira jonas", "event | cinema | 2026-12-25 | 20:15 | Mira + Jonas" }, { "swim all of us 14:00", "event | swim | 2026-12-22 | 14:00 | all of us" }, { "note: neighbour has our key", "note | neighbour has our key" },
    { "jonas: mon early, tue early, wed off, thu late", "event | jonas early | 2026-12-28 | Jonas + jonas early tue + jonas off 30.12. + jonas late 31.12." }, { "climbing starts at 18:00 on thursday", "event | climbing | 2026-12-24 | 18:00" },
    { "Jonas early shift monday, late shift tuesday", "event | Jonas early shift | 2026-12-28 | Jonas + Jonas late shift tuesday" }, { "coffee's empty", "shopping | coffee" }, { "theo needs costume friday, lena needs cake saturday", "todo | theo needs costume | 2026-12-25 + lena needs cake saturday" },
    { "jonas home late tmr", "event | jonas home late | 2026-12-23 | Jonas" }, { "theo late for school tmr", "todo | theo late for school | 2026-12-23" }, { "nights next week", "event | nights | 2026-12-28..2027-01-03" },
    { "dinner bergers sat", "dinner | bergers | 2026-12-26" }, { "dinner rice and beans tmr", "dinner | rice and beans | 2026-12-23" }, { "dinner chicken curry sat", "dinner | chicken curry | 2026-12-26" },
    { "jonas can u call the plumber pls?", "todo | call the plumber | Jonas" }, { "jonas says we need milk", "shopping | milk" }, { "jonas pls take the bins out", "todo | take the bins out | Jonas" },
    { "jonas get milk", "shopping | milk" }, { "jonas buy bread and eggs tmr", "todo | buy bread and eggs | 2026-12-23 | Jonas" }, { "can you get milk", "shopping | milk" },
    { "can you pick up theo fri 3pm jonas", "event | pick up theo | 2026-12-25 | 15:00 | Theo + Jonas" }, { "jonas can you pick up theo fri 3pm", "event | pick up theo | 2026-12-25 | 15:00 | Theo + Jonas" },
    { "theo can you tidy your room", "todo | tidy your room | Theo" }, { "lena can you feed oskar tmr", "todo | feed oskar | 2026-12-23 | Lena" }, { "lena please feed oskar", "todo | feed oskar | Lena" },
    { "pls call the dentist", "todo | call the dentist" }, { "call the dentist pls", "todo | call the dentist" }, { "bananas??", "shopping | bananas" },
    { "lena cycles to school on her own now", "memory | lena cycles to school on her own now | 2026-12-22 | Lena" }, { "theo 21,5 kg", "note | theo 21,5 kg | Theo" }, { "theo is 118 cm tall", "note | theo is 118 cm tall | Theo" },
    { "jonas shoes 43", "note | jonas shoes 43 | Jonas" }, { "fri theo kinderarzt 8.30", "event | theo kinderarzt | 2026-12-25 | 08:30 | Theo" }, { "thu 5 lena climbing", "event | lena climbing | 2026-12-24 | 17:00 | Lena" },
    { "lena orthodontist 14 jan 1545", "event | lena orthodontist | 2027-01-14 | 15:45 | Lena" }, { "theo playdate w emil sat afternoon", "event | theo playdate with emil (afternoon) | 2026-12-26 | Theo" },
    { "pick up cake sat b4 12", "todo | pick up cake before 12 | 2026-12-26" }, { "theo sports day next fri", "event | theo sports day | 2027-01-01 | Theo" },
    { "theo needs gluestick for school tmr", "todo | theo needs gluestick for school | 2026-12-23" }, { "bake sale fri bring muffins", "event | bake sale bring muffins | 2026-12-25" },
    { "pay school trip lena by fri", "todo | pay school trip lena | 2026-12-25" }, { "pay school trip 35 eur lena", "todo | pay school trip 35 eur lena" }, { "car mot jan", "todo | car mot | 2027-01-01" },
    { "renew passport theo feb", "todo | renew passport theo | 2027-02-01" }, { "heating broken call landlord tmr", "todo | heating broken call landlord | 2026-12-23" },
    { "plumber wed btw 9 and 11", "event | plumber | 2026-12-23 | 09:00" }, { "pick up parcel at post office tmr", "todo | pick up parcel at post office | 2026-12-23" },
    { "oskar vaccination 7 jan 1630", "event | oskar vaccination | 2027-01-07 | 16:30" }, { "lena wants chalk bag for xmas", "gift_idea | chalk bag | Lena" }, { "toilet paper out", "shopping | toilet paper" },
    { "coffee almost gone", "shopping | coffee" }, { "shampoo lena", "shopping | shampoo lena" }, { "pizza tmr", "dinner | pizza | 2026-12-23" },
    { "mon risotto tue pasta wed soup", "dinner | risotto | 2026-12-28 + tue pasta + 2026-12-30 soup" }, { "dinner tacos sat w bergers", "event | dinner tacos with bergers | 2026-12-26" },
    { "tacos sat with the bergers 6pm", "event | tacos with the bergers | 2026-12-26 | 18:00" }, { "theo tooth out!", "memory | theo tooth out! | 2026-12-22 | Theo" },
    { "lena got an a in english", "memory | lena got an a in english | 2026-12-22 | Lena" }, { "lena shoes 38", "note | lena shoes 38 | Lena" }, { "jonas ward ext 4412", "note | jonas ward ext 4412 | Jonas" },
    { "lena allergic penicillin", "note | lena allergic penicillin | Lena" }, { "theos teacher frau lindner", "note | theo's teacher frau lindner | Theo" },
    { "school closes 12 on fri", "event | school closes | 2026-12-25 | 12:00" }, { "schulfrei 6 jan", "event | schulfrei | 2027-01-06" },
    { "jonas pickup theo fri 15", "event | jonas pickup theo | 2026-12-25 | 15:00 | Theo + Jonas" }, { "lena home alone thu", "event | lena home alone | 2026-12-24 | Lena" },
    { "mia sleeps over sat", "event | mia sleeps over | 2026-12-26" }, { "jonas early mon", "event | jonas early | 2026-12-28 | Jonas" }, { "jonas works sat", "event | jonas works | 2026-12-26 | Jonas" },
    { "me yoga wed 8pm", "event | yoga | 2026-12-23 | 20:00 | Mira" }, { "haircut me fri 5", "event | haircut | 2026-12-25 | 17:00 | Mira" }, { "date night sat", "event | date night | 2026-12-26" },
    { "jonas pls fix the tap", "todo | fix the tap | Jonas" }, { "helga kids sat overnight", "event | helga kids overnight | 2026-12-26 | Helga" },
    { "kids w helga fri 2-6", "event | kids with Helga | 2026-12-25 | 14:00 | Theo + Lena, Helga" }, { "kids to bed early tmr", "event | kids to bed early | 2026-12-23 | Theo + Lena" },
    { "gp call back tmr am", "todo | gp call back (morning) | 2026-12-23" }, { "ring gp tmr", "todo | ring gp | 2026-12-23" }, { "theo sick home tmr", "event | theo sick home | 2026-12-23 | Theo" },
    { "theo bday 5 may", "event | theo bday | 2027-05-05 | yearly | Theo" }, { "helga bday next month", "event | helga bday | 2027-01-01 | Helga" }, { "nye fondue w bergers", "dinner | fondue with bergers | 2026-12-31" },
    { "guests sat 6 people", "event | guests 6 people | 2026-12-26" }, { "bergers over sat 7", "event | bergers over | 2026-12-26 | 19:00" }, { "bergers coming fri eve", "event | bergers coming (evening) | 2026-12-25" },
    { "lunch w sara wed 12.30", "event | lunch with sara | 2026-12-23 | 12:30" }, { "drinks after work thu", "event | drinks after work | 2026-12-24" }, { "mon home office", "event | home office | 2026-12-28" },
    { "office mon thu", "event | office | 2026-12-24+2026-12-28" }, { "learn vocab w lena sun", "todo | learn vocab with lena | 2026-12-27" },
    { "theo first day no stabilisers!!", "memory | theo first day no stabilisers!! | 2026-12-22 | Theo" }, { "oskar asleep in the laundry basket", "memory | oskar asleep in the laundry basket | 2026-12-22" },
    { "best day at the lake", "memory | best day at the lake | 2026-12-22" }, { "snowball fight w bergers was so fun", "memory | snowball fight with bergers was so fun | 2026-12-22" },
    { "dump run sat am", "todo | dump run (morning) | 2026-12-26" }, { "tmr theo swimming bag", "todo | theo swimming bag | 2026-12-23" }, { "2moro jonas late shift", "event | jonas late shift | 2026-12-23 | Jonas" },
    { "jonas on call weekend", "event | jonas on call | 2026-12-26..2026-12-27 | Jonas" }, { "jonas oncall sun", "event | jonas oncall | 2026-12-27 | Jonas" },
    { "lates next week jonas", "event | lates | 2026-12-28..2027-01-03 | Jonas" }, { "nights mon-wed me", "event | nights | 2026-12-28..2026-12-30 | Mira" },
    { "helga away until fri", "event | helga away | 2026-12-22..2026-12-25 | Helga" }, { "bergers away next week can we feed cat", "event | bergers away can we feed cat | 2026-12-28..2027-01-03" },
    { "theo impfung 12.1. um 10", "event | theo impfung | 2027-01-12 | 10:00 | Theo" }, { "brot kaufen", "shopping | brot" }, { "wir brauchen klopapier", "shopping | klopapier" }, { "we r out of bread", "shopping | bread" },
    { "out of nappies again", "shopping | nappies" }, { "add butter to list", "shopping | butter" }, { "shopping list olives", "shopping | olives" }, { "milk + call vet", "shopping | milk + call vet" },
    { "dinner leftovers", "dinner | leftovers | 2026-12-22" }, { "tea fish fingers thu", "dinner | fish fingers | 2026-12-24" }, { "sat burgers sun roast", "dinner | burgers | 2026-12-26 + sun roast" },
    { "soup tmr dinner", "dinner | soup | 2026-12-23" }, { "fajitas wed pls", "dinner | fajitas | 2026-12-23" }, { "jonas can u pick up theo thu 3", "event | pick up theo | 2026-12-24 | 15:00 | Theo + Jonas" },
    { "jonas could you call the garage", "todo | call the garage | Jonas" }, { "jonas pls book mot", "todo | book mot | Jonas" }, { "can jonas take the bins out", "todo | take the bins out | Jonas" },
    { "can someone feed cat", "todo | feed cat" }, { "lena please empty dishwasher", "todo | empty dishwasher | Lena" }, { "lena needs to bring 5 euro tmr", "todo | bring 5 euro | 2026-12-23 | Lena" },
    { "remind me call mum sun", "todo | call mum | 2026-12-27 | Mira" }, { "teacher says theo needs indoor shoes", "todo | teacher says theo needs indoor shoes" },
    { "theo called spaghetti pasketti", "memory | theo called spaghetti pasketti | 2026-12-22 | Theo" }, { "lena is reading to theo so sweet", "memory | lena is reading to theo so sweet | 2026-12-22 | Lena" },
    { "such a nice evening", "memory | such a nice evening | 2026-12-22" }, { "funny day", "memory | funny day | 2026-12-22" }, { "theos first tooth fell out", "memory | theos first tooth fell out | 2026-12-22" },
    { "theo 1st day skis", "memory | theo 1st day skis | 2026-12-22 | Theo" }, { "theo 119cm", "note | theo 119cm | Theo" }, { "lena 152 cm 41kg", "note | lena 152 cm 41kg | Lena" },
    { "lena shoe 38", "note | lena shoe 38 | Lena" }, { "lena blood group 0-", "note | lena blood group 0- | Lena" }, { "helga blood type b+", "note | helga blood type b+ | Helga" },
    { "kita wifi kinder2026", "note | kita wifi kinder2026" }, { "lena teacher mr klein", "note | lena teacher mr klein | Lena" }, { "lena locker 118", "note | lena locker 118 | Lena" },
    { "theo allergic nuts", "note | theo allergic nuts | Theo" }, { "helga cant eat dairy", "note | helga cant eat dairy | Helga" }, { "car reg B-AB 1234", "note | car reg B-AB 1234" },
    { "boiler serial 88213", "note | boiler serial 88213" }, { "insurance no 5566778", "note | insurance no 5566778" }, { "idea theo drum", "gift_idea | drum | Theo" },
    { "theo xmas idea train set", "gift_idea | train set | Theo" }, { "helga scarf idea", "gift_idea | scarf | Helga" }, { "jonas wants quiet day lol", "memory | jonas wants quiet day lol | 2026-12-22 | Jonas" },
    { "thurs lena eye test 1430", "event | lena eye test | 2026-12-24 | 14:30 | Lena" }, { "lena trumpet concert fri 18 school hall", "event | lena trumpet concert school hall | 2026-12-25 | 18:00 | Lena" },
    { "jonas dentist 19 jan 730", "event | jonas dentist | 2027-01-19 | 07:30 | Jonas" }, { "me gyn 21.1. 8 uhr", "event | gyn | 2027-01-21 | 08:00 | Mira" },
    { "tmr 1530 pick up theo early", "event | pick up theo early | 2026-12-23 | 15:30 | Theo" }, { "sun tea at helgas", "event | tea at helgas | 2026-12-27" },
    { "theo playing at emils tmr til 6", "event | theo playing at emils til 6 | 2026-12-23 | Theo" }, { "lena at mias till sun", "event | lena at mias | 2026-12-22..2026-12-27 | Lena" },
    { "nights fri sat sun", "event | nights | 2026-12-25+2026-12-26+2026-12-27" }, { "swap nights w tom 29 dec", "todo | swap nights with tom | 2026-12-29" }, { "kita closed tmr!!", "event | kita closed | 2026-12-23" },
    { "half day school wed", "event | half day school | 2026-12-23" }, { "cat to vet thurs 5.15", "event | cat to vet | 2026-12-24 | 17:15" }, { "theo stitches out 30 dec", "event | theo stitches out | 2026-12-30 | Theo" },
    { "nit comb", "shopping | nit comb" }, { "ham cheese rolls", "shopping | ham, cheese, rolls" }, { "stuff for packed lunch: ham, rolls", "shopping | ham, rolls" }, { "olive oil n pasta", "shopping | olive oil, pasta" },
    { "defrost freezer jan", "todo | defrost freezer | 2027-01-01" }, { "descale kettle pls jonas", "todo | descale kettle | Jonas" }, { "jonas sort garage weekend", "todo | sort garage | 2026-12-26 | Jonas" },
    { "send forms to school tmr", "todo | send forms to school | 2026-12-23" }, { "call electrician wed am", "todo | call electrician (morning) | 2026-12-23" }, { "buy stamps + post letter", "shopping | stamps + post letter" },
    { "move theo dentist to feb", "todo | move theo dentist | 2027-02-01" }, { "veggie curry tmr", "dinner | veggie curry | 2026-12-23" }, { "mon soup tue omelette", "dinner | soup | 2026-12-28 + tue omelette" },
    { "for helga xmas slippers", "gift_idea | slippers | Helga" }, { "helga likes lavender soap", "memory | helga likes lavender soap | 2026-12-22 | Helga" },
    { "lena read theo a story in bed", "memory | lena read theo a story in bed | 2026-12-22 | Lena" }, { "helga phone 030 99887766", "note | helga phone 030 99887766 | Helga" },
    { "theo weighs 21kg", "note | theo weighs 21kg | Theo" }, { "parents eve 13 jan 7", "event | parents eve | 2027-01-13 | 19:00" }, { "fri 10 theo eye check", "event | theo eye check | 2026-12-25 | 10:00 | Theo" },
    { "wed lena rehearsal 17.30", "event | lena rehearsal | 2026-12-23 | 17:30 | Lena" }, { "logopädie theo mon 14 uhr", "event | logopädie theo | 2026-12-28 | 14:00 | Theo" },
    { "band practice jonas wed 7.30", "event | band practice jonas | 2026-12-23 | 19:30 | Jonas" }, { "book club wed 8", "event | book club | 2026-12-23 | 20:00" }, { "wine w nora fri", "event | wine with nora | 2026-12-25" },
    { "girls night sat", "event | girls night | 2026-12-26" }, { "spa day 9 jan", "event | spa day | 2027-01-09" }, { "gym tmr 6am", "event | gym | 2026-12-23 | 06:00 | Mira" },
    { "run w sara sun 9", "event | run with sara | 2026-12-27 | 09:00" }, { "xmas market sat w helga", "event | xmas market | 2026-12-26 | Helga + Mira" },
    { "cinema sat lena + mia", "event | cinema lena + mia | 2026-12-26 | Lena" }, { "swimming w kids sun morning", "event | swimming with kids (morning) | 2026-12-27" },
    { "fly to porto 3 apr", "event | fly to porto | 2027-04-03" }, { "jonas back sun night", "event | jonas back (night) | 2026-12-27 | Jonas" }, { "jonas home 6 tmr", "event | jonas home | 2026-12-23 | 18:00 | Jonas" },
    { "late shift me tmr", "event | late shift | 2026-12-23 | Mira" }, { "off tmr!", "event | off | 2026-12-23 | Mira" }, { "ring plumber b4 lunch", "todo | ring plumber before lunch" },
    { "lenas room paint jan", "todo | lenas room paint | 2027-01-01" }, { "pack lunches tmr", "todo | pack lunches | 2026-12-23" }, { "milk 2", "shopping | milk 2" }, { "fish pie thu", "dinner | fish pie | 2026-12-24" },
    { "schnitzel tmr", "dinner | schnitzel | 2026-12-23" }, { "eat out fri", "event | eat out | 2026-12-25" }, { "lena got the solo in choir!!", "memory | lena got the solo in choir!! | 2026-12-22 | Lena" },
    { "lena size m now", "note | lena size m now | Lena" }, { "fri dentist jonas cancelled", "event | dentist jonas cancelled | 2026-12-25 | Jonas" },
    { "theo nursery closes 2pm tmr", "event | theo nursery closes | 2026-12-23 | 14:00 | Theo" }, { "kita closes early thu", "event | kita closes early | 2026-12-24" },
    { "lena late home thu", "event | lena late home | 2026-12-24 | Lena" }, { "me late shift wed thu", "event | late shift | 2026-12-23+2026-12-24 | Mira" }, { "nora baby shower 16 jan", "event | nora baby shower | 2027-01-16" },
    { "call w teacher thu 1.15pm", "event | call with teacher | 2026-12-24 | 13:15" }, { "nails me thu 6", "event | nails | 2026-12-24 | 18:00 | Mira" }, { "massage jonas fri", "event | massage jonas | 2026-12-25 | Jonas" },
    { "opticians me 15 jan 9", "event | opticians | 2027-01-15 | 09:00 | Mira" }, { "vaccination theo tmr 0830", "event | vaccination theo | 2026-12-23 | 08:30 | Theo" },
    { "cat vaccination jan", "todo | cat vaccination | 2027-01-01" }, { "ikea delivery wed btw 1 and 5", "event | ikea delivery | 2026-12-23 | 13:00" }, { "plumber coming 8 tmr", "event | plumber coming | 2026-12-23 | 08:00" },
    { "post helgas letter tmr", "todo | post helgas letter | 2026-12-23" }, { "buy bread + pick up theo", "shopping | bread + pick up theo" }, { "pasta sauce", "shopping | pasta sauce" }, { "lightbulbs", "shopping | lightbulbs" },
    { "razors jonas", "shopping | razors jonas" }, { "milk has gone off", "shopping | milk" }, { "get more bin bags pls", "shopping | bin bags" }, { "jonas get bread", "shopping | bread" },
    { "helga could you knit theo a hat", "todo | knit theo a hat | Helga" }, { "lasagne at helgas sun", "event | lasagne at helgas | 2026-12-27" },
    { "mon pasta tue soup wed curry thu pizza fri fish", "dinner | pasta | 2026-12-28 + tue soup + 2026-12-30 curry + 2026-12-31 pizza + 2027-01-01 fish" },
    { "lena helped theo w his shoes", "memory | lena helped theo with his shoes | 2026-12-22 | Lena" }, { "theo and oskar asleep on the rug", "memory | theo and oskar asleep on the rug | 2026-12-22 | Theo" },
    { "lena cooked dinner alone!", "memory | lena cooked dinner alone! | 2026-12-22 | Lena" }, { "we got lost in the woods lol", "memory | we got lost in the woods lol | 2026-12-22" },
    { "theos word of the day: snozzle", "memory | theos word of the day: snozzle | 2026-12-22" }, { "theo weight 21.5 kg", "note | theo weight 21.5 kg | Theo" }, { "lena height 153", "note | lena height 153 | Lena" },
    { "theo nut allergy", "note | theo nut allergy | Theo" }, { "jonas passport no C01X00T47", "note | jonas passport no C01X00T47 | Jonas" }, { "lena class 8b room 214", "note | lena class 8b room 214 | Lena" },
    { "helga birthday 5 may 1950", "note | helga birthday 5 may 1950 | Helga" }, { "bergers address rosenweg 4", "note | bergers address rosenweg 4" }, { "theo reading day thu", "event | theo reading day | 2026-12-24 | Theo" },
    { "crazy hair day fri", "event | crazy hair day | 2026-12-25" }, { "theo show and tell mon", "event | theo show and tell | 2026-12-28 | Theo" }, { "jumper day fri", "event | jumper day | 2026-12-25" },
    { "lena swim meet 23 jan all day", "event | lena swim meet all day | 2027-01-23 | Lena" }, { "jonas colleague leaving do fri 7", "event | jonas colleague leaving do | 2026-12-25 | 19:00 | Jonas" },
    { "theos haircut b4 xmas", "todo | theos haircut | 2026-12-24" }, { "me bloods tmr fasting 7.15", "event | bloods fasting | 2026-12-23 | 07:15 | Mira" },
    { "lena sleeps at mias sat", "event | lena sleeps at mias | 2026-12-26 | Lena" }, { "mia here for tea weds", "event | mia here for tea | 2026-12-23" },
    { "theo pickup 1 today early", "event | theo pickup early | 2026-12-22 | 13:00 | Theo" }, { "jonas nightshift tonight", "event | jonas nightshift | 2026-12-22 | Jonas" },
    { "im on call sun", "event | on call | 2026-12-27 | Mira" }, { "2 night shifts next week mon tue", "event | 2 night shifts | 2026-12-28+2026-12-29" },
    { "lena drama club starts 13 jan", "event | lena drama club starts | 2027-01-13 | Lena" }, { "last day of school wed", "event | last day of school | 2026-12-23" },
    { "walk w sara tmr after kita", "event | walk with sara after kita | 2026-12-23" }, { "boxing day walk helga", "event | walk helga | 2026-12-26 | Helga" },
    { "sat am tidy cellar jonas", "todo | tidy cellar (morning) | 2026-12-26 | Jonas" }, { "print lena essay b4 school", "todo | print lena essay before school" }, { "semi skimmed milk", "shopping | semi skimmed milk" },
    { "ibuprofen kids", "shopping | ibuprofen kids" }, { "washing up sponges", "shopping | washing up sponges" }, { "beans tinned x4", "shopping | beans tinned x4" }, { "oat milk again", "shopping | oat milk again" },
    { "pasta bake tmr", "dinner | pasta bake | 2026-12-23" }, { "sat raclette with bergers 6", "event | raclette with bergers | 2026-12-26 | 18:00" },
    { "theo tea early 5 tmr", "event | theo tea early | 2026-12-23 | 17:00 | Theo" }, { "lena fancy a telescope", "gift_idea | telescope | Lena" }, { "jonas bday headphones maybe", "gift_idea | headphones | Jonas" },
    { "theo: do cats have birthdays", "memory | theo: do cats have birthdays | 2026-12-22 | Theo" }, { "theo named the snowman kevin", "memory | theo named the snowman kevin | 2026-12-22 | Theo" },
    { "mia and lena giggling all night", "memory | mia and lena giggling all night | 2026-12-22 | Lena" }, { "oskar fell in the bath haha", "memory | oskar fell in the bath haha | 2026-12-22" },
    { "sunset at the lake with everyone", "memory | sunset at the lake with everyone | 2026-12-22" }, { "lena shoe size now 39", "note | lena shoe size now 39 | Lena" },
    { "theo epipen expires june 2027", "todo | theo epipen expires | 2027-06-01" }, { "lena bus pass 77120", "note | lena bus pass 77120 | Lena" }, { "jonas shirt collar 41", "note | jonas shirt collar 41 | Jonas" },
    { "theo cant have honey melon", "note | theo cant have honey melon | Theo" }, { "wlan gast sonne99", "note | wlan gast sonne99" }, { "car insurance ab-123456", "note | car insurance ab-123456" },
    { "spare key at noras", "note | spare key at noras" }, { "thurs swim theo bring towel", "event | swim theo bring towel | 2026-12-24 | Theo" },
    { "sat birthday lunch grandad 12.30", "event | birthday lunch grandad | 2026-12-26 | 12:30" }, { "lena to nora after school thu", "event | lena to nora after school | 2026-12-24 | Lena" },
    { "jonas dinner w clients tue", "event | jonas dinner with clients | 2026-12-29 | Jonas" }, { "book fair at school tmr", "event | book fair at school | 2026-12-23" },
    { "me nights 28th to 30th", "event | nights | 2026-12-28..2026-12-30 | Mira" }, { "got the 24th off", "event | off | 2026-12-24 | Mira" },
    { "helga looks after kids tue", "event | helga looks after kids | 2026-12-29 | Helga" }, { "hair colour me 9 jan 14h", "event | hair colour | 2027-01-09 | 14:00 | Mira" },
    { "new fridge comes 29 dec", "event | new fridge comes | 2026-12-29" }, { "carol singing tmr 5pm church", "event | carol singing church | 2026-12-23 | 17:00" }, { "lena feed fish pls", "todo | feed fish | Lena" },
    { "theo present for kita friend", "todo | theo present for kita friend" }, { "clean gutters nov", "todo | clean gutters | 2027-11-01" }, { "loo roll", "shopping | loo roll" },
    { "pancake day tue", "event | pancake day | 2026-12-29" }, { "jacket spuds tmr", "dinner | jacket spuds | 2026-12-23" }, { "pizza sat at noras", "event | pizza at noras | 2026-12-26" },
    { "lena wants a skateboard for her bday", "gift_idea | skateboard | Lena" }, { "theo dreaming of a walkie talkie", "gift_idea | walkie talkie | Theo" }, { "helga candle or tea as a gift", "gift_idea | candle or tea | Helga" },
    { "lena let theo win at uno", "memory | lena let theo win at uno | 2026-12-22 | Lena" }, { "jonas burnt the pancakes and we laughed", "memory | jonas burnt the pancakes and we laughed | 2026-12-22 | Jonas" },
    { "two rainbows over the house", "memory | two rainbows over the house | 2026-12-22" }, { "mama i love you more than pizza - theo", "memory | mama i love you more than pizza - theo | 2026-12-22 | Theo" },
    { "oskar and theo napping", "memory | oskar and theo napping | 2026-12-22 | Theo" }, { "lena taller than helga now!", "memory | lena taller than helga now! | 2026-12-22 | Lena" },
    { "lena trousers 158", "note | lena trousers 158 | Lena" }, { "lena has a wheat allergy", "note | lena has a wheat allergy | Lena" }, { "wifi upstairs maus2020", "note | wifi upstairs maus2020" },
    { "theos kita group is called foxes", "note | theo's kita group is called foxes | Theo" }, { "bin day is thursday", "todo | bin day | 2026-12-24" }, { "bike lock 3391", "note | bike lock 3391" },
    { "theo cant swallow pills", "note | theo cant swallow pills | Theo" },
  }) do eq(line(c[1]), c[2], c[1]) end
  for text, want in pairs({
    ["jonas working from home tmr"] = "event", ["kids party bags for sat"] = "todo", ["rubber gloves"] = "shopping", ["cat litter nearly out"] = "shopping",
    ["birthday napkins"] = "shopping", ["nappies size 5"] = "shopping", ["tmr risotto lena cooks"] = "dinner", ["ramen thu lena cooks"] = "dinner", ["gulasch sun"] = "dinner",
    ["we got soaked and laughed all the way"] = "memory", ["theo proud he can tie laces"] = "memory", ["snowed all day kids so happy"] = "memory",
    ["theo inhaler 2 puffs"] = "note", ["theo not allowed peanuts"] = "note", ["bergers house number 14"] = "note", ["parking spot 23"] = "note",
    ["lena cooks thu"] = "todo", ["theo not allowed to swim"] = "todo", ["party sat"] = "event", ["ring jonas"] = "todo",
  }) do eq(line(text):match("^%a+"), want, text) end
  for text, want in pairs({ ["6 bread rolls"] = "shopping", ["6 burger buns"] = "shopping", ["2 cat food"] = "shopping", ["2 cinema tickets"] = "todo", ["2 weeks bread"] = "todo", ["3 pm milk"] = "event" }) do eq(line(text):match("^%a+"), want, text) end
  for text, day in pairs({ ["14 uhr team mo"] = "mo", ["team mo 14 uhr"] = "mo", ["zahnarzt mi 15 uhr"] = "mi" }) do eq(read(text).hint, "Which day is \226\128\156" .. day .. "\226\128\157?", text) end
  for text, n in pairs({ ["6 bread rolls"] = 1, ["2 packs bread rolls"] = 1, ["4 cheese rolls"] = 1, ["eggs rolls milk"] = 3, ["6 bread rolls milk"] = 2 }) do eq(#FH.capture.items(text), n, text) end
  for _, text in ipairs({ "dentist fri 8 o'clock", "dentist fri 8 oclock", "dentist fri 8 uhr", "dentist fri 8h", "dentist fri 8" }) do eq(line(text), "event | dentist | 2026-12-25 | 08:00", text) end
  eq(line("dentist fri 14h30"), "event | dentist | 2026-12-25 | 14:30", "the French way")
  -- A word that looks like a day is asked for, and today is not taken in silence.
  local odd = read("dentist wdnsday 4pm")
  eq(odd.kind .. " " .. tostring(odd.date) .. " " .. odd.hint .. " " .. odd.unread, "todo nil Which day is \226\128\156wdnsday\226\128\157? date", "asked, with no day of its own")
  eq(read("handwerker di 9 uhr").strange, "di", "a German one, too")
  eq(tostring(read("lena choir 23:50").no_day) .. tostring(read("lena choir fri 23:50").no_day) .. tostring(read("lena choir today 23:50").no_day), "truenilnil", "a time without a day says that today was taken")
  for _, text in ipairs({ "dentist next week", "call the bank next week" }) do eq(read(text).ends_on, nil, "one thing in that week: " .. text) end
  for _, text in ipairs({ "dinner with helga fri 7pm", "dinner at sam's sat" }) do eq(read(text).kind, "event", "guests, and no dish: " .. text) end
  for _, text in ipairs({ "tommy", "toni 4pm", "monsoon", "satin", "mark sat down" }) do eq(read(text).strange, nil, "no day: " .. text) end
  local place = read("theo blood type a+").place
  eq(place.field .. place.value, "bloodA+", "where it fits on his page")
  eq(read("theo nut allergy").place.value, "nut", "an allergy, the short way")
  for _, text in ipairs({ "theo allergic nuts", "nora likes gin" }) do truthy(read(text).kind ~= "shopping", "never on the shopping list: " .. text) end
  eq(read("we were out of town").kind ~= "shopping", true, "out of town is nothing to buy")
  -- What comes every day at a time and is something to do wants a tick.
  for _, text in ipairs({ "Give Theo his tablet every day at 7:00", "Theo antibiotics every day 8:00", "take vitamins every day 8:00" }) do eq(read(text).kind, "todo", "to be ticked off: " .. text) end
  eq(read("football practice every day 17:00").kind, "event", "and practice is where one goes")
  for text, day in pairs({ ["last weekend at the zoo"] = "2026-12-19", ["Easter 2024 at the lake"] = "2024-03-31", ["summer holiday 2023"] = "2023-07-15", ["the day we got Oskar, May 2021"] = "2021-05-15" }) do
    eq(read(text).kind .. " " .. tostring(read(text).date), "memory " .. day, "long gone: " .. text)
  end
  for _, text in ipairs({ "tax return 2023", "photo book 2024", "summer holiday photos 2023", "last invoice 2024" }) do eq(read(text).kind, "todo", "still to be done: " .. text) end
  for _, text in ipairs({ "lena class trip 11 jan bus leaves 7.45", "class trip 11 jan lena", "pyjama day kita wed", "kita shut fri", "haircut lena fri after school" }) do eq(read(text).kind, "event", "on the calendar: " .. text) end
  eq(read("lena class trip 11 jan bus leaves 7.45").time, "07:45", "a time behind “leaves”")
  for _, text in ipairs({ "pay lena class trip by fri", "class trip money fri", "birthday cake sat", "pay 7.45 to nursery" }) do eq(read(text).kind, "todo", "to be done: " .. text) end
  for _, text in ipairs({ "theo first wobbly tooth", "lena got into the choir" }) do eq(read(text).kind, "memory", "a joy: " .. text) end
  truthy(read("theo got into a fight").kind ~= "memory", "and that is none")
  eq(read("We are away 2 to 5 January").title, "We are away", "not only “away”")
  eq(read("Trip to Helga 2 to 5 January").person_id, nil, "where they go is not who goes")
  eq(read("Helga turns 73 on 14 February every year").kind, "event", "a birthday is nothing to tick")
end

-- What is bought, who is expected, and what somebody cannot do.
do
  local function read(text) return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }) end
  for text, want in pairs({ ["tomatoes 1kg"] = "tomatoes 1kg", ["potatoes 2 kg"] = "potatoes 2 kg", ["milk, flour 500g"] = "milk|flour 500g", ["oskar food"] = "oskar food", ["rabbit food"] = "rabbit food",
    ["sellotape, wrapping paper, card for lena"] = "sellotape|wrapping paper|card for lena", ["remember milk"] = "milk", ["remember the eggs"] = "eggs" }) do
    eq(read(text).kind .. " " .. table.concat(read(text).items or {}, "|"), "shopping " .. want, "to buy: " .. text)
  end
  for _, text in ipairs({ "bought milk", "got eggs", "run 5 km", "lamp for lena, call theo", "wrap card for lena, sellotape, pay rent", "remember the zoo", "school food" }) do truthy(read(text).kind ~= "shopping", "nothing to buy: " .. text) end
  for text, want in pairs({ ["dr appt theo 3 jan"] = "event 2027-01-03", ["heating engineer tomorrow morning"] = "event 2026-12-23", ["plumber friday"] = "event 2026-12-25", ["window cleaner 5 jan"] = "event 2027-01-05", ["vet monday"] = "event 2026-12-28",
    ["haircut lena friday"] = "event 2026-12-25", ["car mot 14 jan"] = "event 2027-01-14", ["jonas out with tim fri"] = "event 2026-12-25",
    ["plumber invoice friday"] = "todo 2026-12-25", ["call the plumber friday"] = "todo 2026-12-25", ["oven cleaner friday"] = "todo 2026-12-25", ["new electrician for the hall friday"] = "todo 2026-12-25" }) do
    eq(read(text).kind .. " " .. tostring(read(text).date), want, "who is expected: " .. text)
  end
  for text, want in pairs({ ["lena cant pick up theo wednesday"] = "event Lena can't pick up Theo pick up Theo Lena", ["jonas can not do bedtime friday"] = "event Jonas can't do bedtime do bedtime Jonas",
    ["the babysitter can’t come friday"] = "event the babysitter can't come nil nil", ["theo cant go swimming tomorrow"] = "event Theo can't go swimming nil Theo", ["jonas wont collect lena thu"] = "event Jonas won't collect Lena collect Lena Jonas" }) do
    local r = read(text)
    eq(r.kind .. " " .. r.title .. " " .. tostring(r.cannot) .. " " .. (r.person_name or "nil"):match("^%S+"), want, "news of that day: " .. text)
  end
end

-- A phone makes a full stop of a double space.
do
  local function read(text, more)
    local opts = { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  for _, c in ipairs({
    { "dentist lena friday 15:30.", "2026-12-25 15:30 dentist lena" }, { "dentist lena friday at 9:15. bring card", "2026-12-25 09:15 dentist lena, bring card" },
    { "haircut lena on friday 3pm.", "2026-12-25 15:00 haircut lena" }, { "Your appointment at Dr. Weber is confirmed for 14.01.2027 at 09:30.", "2027-01-14 09:30 Your appointment at Dr. Weber is confirmed" },
    { "vet oskar 28 dec 9.45.", "2026-12-28 09:45 vet oskar" }, { "ortho lena thursday 9.", "2026-12-24 09:00 ortho lena" }, { "choir friday 3 p.m. in church", "2026-12-25 15:00 choir in church" },
    { "football theo sat 3-5.", "2026-12-26 15:00 football theo" }, { "party 9.1. 3pm.", "2027-01-09 15:00 party" }, { "dentist theo 14.1. 15:30", "2027-01-14 15:30 dentist theo" }, { "dentist theo on the 5.", "2027-01-05 nil dentist theo" },
  }) do
    local r = read(c[1])
    eq(tostring(r.date) .. " " .. tostring(r.time) .. " " .. r.title .. tostring(r.hint or ""), c[2], "a full stop behind the time: " .. c[1])
  end
  for text, word in pairs({ ["haircut lena friday 25:00."] = "25:00", ["haircut lena friday 15:75"] = "15:75", ["gym thursday until 9."] = "until 9", ["choir friday before 6."] = "before 6" }) do
    truthy((read(text).hint or ""):find(word, 1, true), "a time that stays in the name is said: " .. text)
  end
  eq(tostring(read("pay 14.30 friday").hint), "nil", "an amount is no time")
  -- The nearest of the days first, and days in a row stay one week.
  for text, days in pairs({ ["theo pe kit monday and thursday"] = "2026-12-24 2026-12-28", ["swimming tue and thu 5pm"] = "2026-12-24 2026-12-29", ["jonas nights mon tue wed"] = "2026-12-28 2026-12-29 2026-12-30", ["theo pe kit monday and thursday every week"] = "2026-12-24 2026-12-28" }) do
    local r = read(text)
    eq(r.date .. " " .. table.concat(r.also or {}, " "), days, "nearest first: " .. text)
  end
end

-- Under a photo a thing is what is on it, unless she says to buy it, and "me" is whoever writes.
do
  local function read(text, photos)
    return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1], photos = photos, photo_days = photos and { "2026-12-20" } or nil })
  end
  for text, kind in pairs({ ["Raspberries!"] = "memory", ["Picking apples"] = "memory", ["milk and eggs"] = "memory", ["buy raspberries"] = "shopping", ["shopping: apples, milk"] = "shopping" }) do
    eq(read(text, true).kind, kind, "with a photo: " .. text)
    eq(read(text).kind, "shopping", "and without: " .. text)
  end
  eq(read("Papa on the ferry", true).whois, "Papa", "who is that?")
  eq(tostring(read('Theo said: "Papa, the moon follows us"', true).whois), "nil", "not whom a child speaks to")
  local function about(text)
    local out = {}
    for i, p in ipairs(FH.capture.all_about(text, PEOPLE, PEOPLE[1])) do out[i] = p.id == PEOPLE[1].id and "me" or p.name:match("^%S+") end
    return table.concat(out, " ")
  end
  for text, who in pairs({ ["Lena and me on the ferry"] = "Lena me", ["me and Lena baking"] = "Lena me", ["Theo told me a joke"] = "Theo", ["Ferry with Theo and I"] = "Theo me", ["I laughed about Theo"] = "Theo" }) do
    eq(about(text), who, "who is in it: " .. text)
  end
end

-- Several of them in a row, and words for a day and a time ---------------------------------------------
do
  local function read(text, day)
    return FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1], day = day })
  end
  for text, want in pairs({
    ["haircut Sat 11:00 Theo, Lena"] = "event haircut|Theo|Lena", ["Theo, Lena and Mira to the dentist Monday 10:00"] = "event Theo, Lena and Mira to the dentist|Theo|Lena, Mira",
    ["Theo, Lena and I to the zoo Saturday"] = "event Theo, Lena and I to the zoo|Theo|Lena, Mira", ["Theo and Lena haircut Saturday"] = "event Theo and Lena haircut|Theo|Lena",
    ["take Theo to swimming every Saturday 9:00 with Jonas and Mira in turns"] = "event take Theo to swimming|Theo|in turns with Jonas, Mira",
  }) do
    local r = read(text)
    eq(r.kind .. " " .. r.title .. "|" .. tostring(r.person_name):match("^%S+") .. "|" .. tostring(r.with), want, "all of them: " .. text)
  end
  eq(read("Theo, Lena and Jonas baked cookies").title, "Theo, Lena and Jonas baked cookies", "a memory keeps its words")
  eq(read("ask Lena, Theo and Mira about the trip").title, "ask Lena, Theo and Mira about the trip", "so does a job about them")
  eq(read("swimming on the weekend").date, "2026-12-26", "on the weekend")
  local r = read("pay rent on the last day of the month")
  eq(r.title .. " " .. r.date, "pay rent 2026-12-31", "the last day of the month")
  r = read("book club 20:00 Mira until 22:00")
  eq(r.title .. " " .. r.time .. " " .. r.time_to, "book club 20:00 22:00", "a name between the times")
  -- Under the "Add" of a day.
  r = read("call mum and buy bread", "2026-12-24")
  eq(r.kind .. " " .. r.title .. " + " .. tostring(r.job), "shopping bread + call mum", "two things in the Add of a day")
  r = read("call the bank and buy birthday candles")
  eq(r.kind .. " " .. r.title .. " + " .. tostring(r.job), "shopping birthday candles + call the bank", "what is to buy by itself is it here as well")
end

-- What stands around one entry, and several in one line (18-apart.lua) ----------------------------------
do
  local people = {}
  for i, p in ipairs(PEOPLE) do
    local first = p.name:match("^%S+")
    people[i] = { id = p.id, name = p.name, short = p.short, birthday = p.birthday or first == "Lena" and "2015-05-03" or first == "Theo" and "2020-04-09" or nil }
  end
  local opts = { today = "2026-12-22", people = people, me = people[1] }
  local function short(text, day)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = people, me = people[1], day = day })
    local out = { r.kind, r.title }
    for _, key in ipairs({ "date", "ends_on", "time", "repeats", "with" }) do if r[key] then out[#out + 1] = r[key] end end
    return table.concat(out, " | ") .. (r.more and " + " .. table.concat(r.more, " + ") or "")
  end
  for text, want in pairs({
    ["jonas nights until sunday"] = "event | jonas nights | 2026-12-22 | 2026-12-27", ["paediatrician closed until 4 jan"] = "event | paediatrician closed | 2026-12-22 | 2027-01-04",
    ["library books until friday"] = "todo | library books | 2026-12-25",
    ["Jonas early mon, late tue, night wed"] = "event | Jonas early | 2026-12-28 + Jonas late tue + Jonas night 30.12.",
    ["theo swimming tue 16:00 lena choir wed 17:00"] = "event | theo swimming | 2026-12-29 | 16:00 + lena choir wed 17:00",
    ["Emma's birthday 3 feb"] = "event | Emma's birthday | 2027-02-03 | yearly", ["Emma's birthday saturday 14:00"] = "event | Emma's birthday | 2026-12-26 | 14:00",
    ["Emma's birthday party 3 feb"] = "event | Emma's birthday party | 2027-02-03",
    ["beer for friday"] = "shopping | beer for friday", ["milk 2x, eggs, cheese, wine for saturday"] = "shopping | milk 2x, eggs, cheese, wine for saturday",
    ["soup for friday"] = "dinner | soup | 2026-12-25", ["order cake for friday"] = "todo | order cake for friday",
    ["kids haircut saturday 10"] = "event | kids haircut | 2026-12-26 | 10:00 | Lena", ["kids party sat 14:00"] = "event | kids party | 2026-12-26 | 14:00",
    ["theo dentist quarter to nine tomorrow"] = "event | theo dentist | 2026-12-23 | 08:45", ["dentist tomorrow ten to nine"] = "event | dentist | 2026-12-23 | 08:50",
    ["dentist tomorrow at nine"] = "event | dentist | 2026-12-23 | 09:00", ["dentist tomorrow ten past three"] = "event | dentist | 2026-12-23 | 15:10",
    ["pick up cake friday"] = "todo | pick up cake | 2026-12-25", ["pick up cake jonas"] = "todo | pick up cake", ["pick up milk"] = "shopping | milk", ["pick up 12 eggs"] = "shopping | 12 eggs",
    ["Theo needs a costume for the 15th"] = "todo | Theo needs a costume | 2027-01-15", ["theo gets picked up by max mum fri 15:00"] = "event | theo gets picked up by max mum | 2026-12-25 | 15:00",
    ["theo picked up by max mum fri"] = "todo | theo gets picked up by max mum | 2026-12-25", ["pick up theo 12"] = "event | pick up theo | 2026-12-22 | 12:00", ["pick up theo tomorrow at half past 3"] = "event | pick up theo | 2026-12-23 | 15:30",
    ["jonas early mon tue, late thu fri"] = "event | jonas early | 2026-12-28 + jonas late 31.12., 1.1.", ["jonas nights mon-wed, off thu fri"] = "event | jonas nights | 2026-12-28 | 2026-12-30 + jonas off 31.12., 1.1.",
    ["jonas late 28.12. 29.12. early 30.12."] = "event | jonas late | 2026-12-28 + jonas early 30.12.", ["jonas free sunday"] = "event | jonas off | 2026-12-27",
    ["dentist friday week"] = "event | dentist | 2027-01-01", ["helga babysits saturday 19:00"] = "event | helga babysits | 2026-12-26 | 19:00", ["lena practice piano every day"] = "todo | lena practice piano | 2026-12-22 | daily",
    ["sat 11 hairdresser"] = "event | hairdresser | 2026-12-26 | 11:00", ["thurs 5 climbing comp lena"] = "event | climbing comp lena | 2026-12-24 | 17:00", ["tue 8 blood test mira"] = "event | blood test mira | 2026-12-29 | 08:00",
    ["lena dentist friday 3 dr weber"] = "event | lena dentist dr weber | 2026-12-25 | 15:00", ["friday 3 cakes for school"] = "todo | 3 cakes for school | 2026-12-25", ["sat 2 loads of washing"] = "todo | 2 loads of washing | 2026-12-26",
    ["saturday 5 friends for dinner"] = "todo | 5 friends for dinner | 2026-12-26", ["ben's party sat 3pm, tel 0170 1234567"] = "event | ben's party, tel 0170 1234567 | 2026-12-26 | 15:00",
    ["Party at Ben's Saturday 2-5pm, Ben's mum 0170 1234567"] = "event | Party at Ben's, Ben's mum 0170 1234567 | 2026-12-26 | 14:00", ["Helga 0170 1234567"] = "note | Helga 0170 1234567",
    ["tmrw pediatrician theo 8.15"] = "event | pediatrician theo | 2026-12-23 | 08:15", ["swimming theo tuesdays 16:00 until end of june"] = "event | swimming theo | 2026-12-22 | 16:00 | weekly",
    ["vacuum Lena every Saturday"] = "todo | vacuum | 2026-12-26 | weekly",
    ["parents evening 14 jan"] = "event | parents evening | 2027-01-14", ["dentist lena friday 15:30 dr braun"] = "event | dentist dr braun | 2026-12-25 | 15:30", ["dentist lena friday dr braun"] = "event | dentist dr braun | 2026-12-25", ["book club tuesday"] = "event | book club | 2026-12-29", ["babysitter friday"] = "event | babysitter | 2026-12-25", ["open day 23 jan"] = "event | open day | 2027-01-23", ["visitors on sunday"] = "event | visitors | 2026-12-27",
    ["cleaning lady friday"] = "event | cleaning lady | 2026-12-25", ["lena has theo wednesday"] = "event | lena has theo | 2026-12-23", ["christmas cards friday"] = "todo | christmas cards | 2026-12-25",
    ["the day after tomorrow bring bottles back"] = "todo | bring bottles back | 2026-12-24", ["theo at emil's friday till 18:00"] = "event | theo at emil's till 18:00 | 2026-12-25",
    ["ask jonas if he can take theo on friday"] = "todo | ask jonas if he can take theo on friday",
    ["pharmacy: cough syrup, plasters"] = "shopping | cough syrup, plasters", ["dm: shampoo, toothpaste"] = "shopping | shampoo, toothpaste", ["school: sign the form"] = "todo | school: sign the form",
    ["We all went to the lake 3 August"] = "memory | We all went to the lake 3 August | 2026-08-03", ["We all have dinner 3 August"] = "event | We all have dinner | 2027-08-03",
    ["Lena lead climbed for the first time without falling and then hugged her coach"] = "memory | Lena lead climbed for the first time without falling and then hugged her coach | 2026-12-22",
    ["Lena swam for the first time tomorrow"] = "todo | Lena swam for the first time | 2026-12-23",
    ["lunch box theo tomorrow"] = "todo | lunch box theo | 2026-12-23", ["first snow today"] = "memory | first snow today | 2026-12-22",
  }) do eq(short(text), want, text) end
  local late = FH.capture.parse("Jonas late shift 28.12, 29.12, 30.12", opts)
  eq(late.date .. " " .. table.concat(late.also, " "), "2026-12-28 2026-12-29 2026-12-30", "dates with a comma are a list")
  eq(FH.capture.parse("swimming theo tuesdays 16:00 until end of june", opts).until_day, "2027-06-30", "the last day of it")
  eq(FH.capture.apart("dentist theo 15:30 fri, take insurance card", opts), nil, "the card is for that day")
  local table_for = FH.capture.parse("book a table for the 15th", opts)
  eq(table_for.title .. "|" .. tostring(table_for.date) .. "|" .. table_for.unread, "book a table for the 15th|nil|date", "the day of the table is not that of the call, and she is told")
  eq(short("jonas nights until sunday", "2026-12-24"), "event | jonas nights | 2026-12-24 | 2026-12-27", "from the day of the Add")

  eq(short("Theo wants pancakes on Thursday"), "dinner | pancakes | 2026-12-24", "a wish for a dinner")
  eq(short("we eat at Helga's on Saturday"), "event | eating at Helga's | 2026-12-26 | all of us", "eating out is arranged")
  eq(short("Remember Lena laughing at the ferry on 5 August"), "memory | Lena laughing at the ferry on 5 August | 2026-08-05", "looks back")
  eq(short("remember Lena singing in the choir on Friday"):match("^%a+"), "todo", "and ahead")
  for text, want in pairs({
    ["need 5 euros for theo thursday"] = "todo | need 5 euros for theo | 2026-12-24", ["need babysitter for 9 jan"] = "todo | need babysitter | 2027-01-09",
    ["need dentist appointment for lena"] = "todo | need dentist appointment for lena", ["we need a babysitter friday"] = "todo | need a babysitter | 2026-12-25",
    ["need a plumber"] = "todo | need a plumber", ["need nappies by Friday"] = "todo | need nappies | 2026-12-25", ["school money 12.50 friday"] = "todo | school money 12.50 | 2026-12-25",
    ["trip money 12.50 by 8 jan"] = "todo | trip money 12.50 | 2027-01-08", ["lunch money 20.00 monday"] = "todo | lunch money 20.00 | 2026-12-28",
  }) do
    eq(short(text), want, text)
    eq(FH.capture.parse(text, opts).time, nil, "no time: " .. text)
  end
  for _, text in ipairs({ "need milk", "need stamps", "need new shoes for theo", "we need bread and butter" }) do eq(FH.capture.parse(text, opts).kind, "shopping", text) end
  for text, want in pairs({ ["party at the millers saturday from 7"] = "19:00", ["get theo from kindergarten 12 tomorrow"] = "12:00", ["church half ten sunday"] = "09:30", ["lunch 12.30 friday"] = "12:30" }) do eq(FH.capture.parse(text, opts).time, want, text) end
  eq(short("pack bags for monday", "2026-12-24"), "todo | pack bags for monday | 2026-12-24", "the day she tapped is the one to pack")
  eq(FH.capture.parse("pack bags for monday", { today = "2026-12-22", people = opts.people, day = "2026-12-24" }).hint, nil, "with nothing to say about it")

  local function lines(text) return table.concat(FH.capture.apart(text, opts) or { "one" }, " | ") end
  for text, want in pairs({
    ["get milk, call dentist and sign form"] = "milk | call dentist | sign form", ["milk, call dentist, theo gym bag tomorrow"] = "milk | call dentist | theo gym bag tomorrow",
    ["call dentist, sign form, book flights"] = "call dentist | sign form | book flights", ["call school and email landlord tomorrow"] = "call school tomorrow | email landlord tomorrow",
    ["milk. call dentist"] = "milk | call dentist", ["buy milk and eggs, call the vet, theo dentist fri 9:00"] = "milk, eggs | call the vet | theo dentist fri 9:00",
  }) do eq(lines(text), want, "apart: " .. text) end
  for _, text in ipairs({ "call dentist and book appointment", "print form, sign it and post it", "wash and fold laundry", "pack bag, water bottle and hat", "tidy up, hoover and mop",
    "order cake and candles", "book hotel and flights", "clean bathroom and kitchen", "milk, eggs and bread", "tidy up and get dressed", "Theo fell off his bike and laughed", "buy milk, call dentist tomorrow",
    "pasta, tomatoes and cheese for dinner", "Lena and Theo dentist Friday", "call Dr. Weber", "ask Helga about Sunday, and tell Jonas" }) do eq(lines(text), "one", "stays one: " .. text) end
end

-- The days of a line under the "Add" of a day -----------------------------------------
do
  local function under(text, day, kind)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1], day = day, kind = kind })
    return r.title .. " " .. tostring(r.date) .. (r.ends_on and ">" .. r.ends_on or "") .. (r.also and "+" .. table.concat(r.also, "+") or "")
  end
  for text, want in pairs({
    ["nights wed to fri"] = "nights 2027-01-13>2027-01-15", ["nights 13-15 Jan"] = "nights 2027-01-13>2027-01-15",
    ["late shift mon tue wed"] = "late shift 2027-01-11+2027-01-12+2027-01-13", ["away 14 to 16 january"] = "away 2027-01-14>2027-01-16",
    ["early 14.1. - 16.1."] = "early 2027-01-14>2027-01-16", ["late shift 28 to 30 Dec"] = "late shift 2026-12-28>2026-12-30",
    ["yoga thursday evening"] = "yoga (evening) 2027-01-14", ["lunch at the lake sunday"] = "lunch at the lake 2027-01-17",
    ["call the school"] = "call the school 2027-01-13",
  }) do eq(under(text, "2027-01-13"), want, "under a Wednesday: " .. text) end
  local function read(text)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] })
    return r.kind .. " " .. tostring(r.title) .. " " .. tostring(r.date)
  end
  for text, want in pairs({
    ["bins out thursday evening"] = "todo bins out (evening) 2026-12-24", ["yoga thursday evening"] = "event yoga (evening) 2026-12-24",
    ["theater tickets 20.2. 18:00 for all of us"] = "event theater tickets 2027-02-20", ["new years eve party 31.12. 19:00"] = "event new years eve party 2026-12-31",
    ["buy train tickets"] = "todo buy train tickets nil", ["what about risotto next Monday for dinner"] = "dinner risotto 2026-12-28",
    ["Oskar comes over tomorrow"] = "event Oskar comes over 2026-12-23",
  }) do eq(read(text), want, "as it is meant: " .. text) end
end

-- Said another way ---------------------------------------------------------------------
do
  local function read(text)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] })
    local out = r.kind .. " " .. tostring(r.title) .. " " .. tostring(r.date) .. (r.ends_on and ">" .. r.ends_on or "") .. (r.time and " " .. r.time or "") .. (r.also and "+" .. table.concat(r.also, "+") or "")
    for _, line in ipairs(r.more or {}) do out = out .. " / " .. line end
    return out
  end
  local WHO = "Jonas"
  local ROSTER = "event " .. WHO .. " early 2026-12-28 / " .. WHO .. " late Tue / " .. WHO .. " off 30.12."
  for text, want in pairs({
    ["swapped shifts, now late on Friday"] = "event W late 2026-12-25", ["swapped his shift, off on Friday"] = "event W off 2026-12-25",
    ["swapped with Ali, works Saturday instead of Sunday"] = "event W works 2026-12-26",
    ["shifts Mon early, Tue late, Wed off"] = ROSTER, ["roster: Mon early, Tue late, Wed off"] = ROSTER,
    ["shift Mon 6-14, Tue 6-14, Wed off"] = "event W shift 2026-12-28 06:00 / W shift 6-14 Tue / W off 30.12.",
    ["next week: early Wed and Thu, off Fri"] = "event W early 2026-12-30+2026-12-31 / W off 1.1.",
    ["not working tomorrow"] = "event W off 2026-12-23", ["has to work on Sunday"] = "event W works 2026-12-27",
    ["needs to work on the shelf Sunday"] = "todo work on the shelf 2026-12-27",
  }) do eq(read(WHO .. " " .. text), (want:gsub("W (%l)", WHO .. " %1")), WHO .. " " .. text) end
  for text, want in pairs({
    ["buy bread and cheese on Saturday"] = "shopping bread for Saturday, cheese for Saturday nil", ["buy milk on 14 January"] = "shopping milk for Thu 14 Jan nil", ["buy tickets on Saturday"] = "todo buy tickets 2026-12-26",
    ["Jonas buys milk tomorrow"] = "todo Jonas buys milk 2026-12-23", ["buy milk tomorrow 17:00"] = "todo buy milk 2026-12-23 17:00",
    ["Jonas picks up Theo, I take Lena to climbing tomorrow"] = "event Jonas picks up Theo 2026-12-23 / I take Lena to climbing tomorrow", ["Jonas brings cake, balloons and a card tomorrow"] = "todo Jonas brings cake, balloons and a card 2026-12-23",
    ["give Theo his medicine at 8"] = "todo give Theo his medicine 2026-12-22 08:00", ["give Theo a lift at 8"] = "event give Theo a lift 2026-12-22 08:00", ["plumber came, 180 euros"] = "note plumber came, 180 euros nil",
    ["late shift until 22:00"] = "event late shift until 22:00 2026-12-22", ["Jonas nights cancelled"] = "todo Jonas night cancelled nil", ["Lena skips lunch"] = "todo Lena skips lunch nil",
    ["school starts later tomorrow, 9:30"] = "event school starts later 2026-12-23 09:30",
    ["We had a lovely evening at Christmas market"] = "memory We had a lovely evening at Christmas market 2026-12-22",
    ["Lovely day at Christmas market"] = "memory Lovely day at Christmas market 2026-12-22", ["Lovely walk at the lake on Sunday 14:00"] = "event Lovely walk at the lake 2026-12-27 14:00",
    ["First snow today, built a snowman"] = "memory First snow today, built a snowman 2026-12-22",
    ["The Christmas play was wonderful"] = "memory The Christmas play was wonderful 2026-12-22", ["party at Christmas"] = "event party 2026-12-25",
  }) do eq(read(text), want, text) end
  -- The way home is on the day of the climbing, a shift is his and the job behind it is mine.
  for text, want in pairs({
    ["Lena climbing tomorrow, Mira picks her up 18:30"] = "event Lena climbing 2026-12-23 / Mira picks up Lena 18:30 tomorrow",
    ["Theo has judo Friday 16:00, pick him up 17:30"] = "event Theo has judo 2026-12-25 16:00 / pick up Theo 17:30 Friday",
    ["Jonas early tomorrow, I pick up Theo"] = "event Jonas early 2026-12-23 / I pick up Theo tomorrow", ["Jonas late tomorrow so I pick up Theo"] = "event Jonas late 2026-12-23 / I pick up Theo tomorrow",
    ["Theo judo tomorrow 16:00, Lena choir 17:30"] = "event Theo judo 2026-12-23 16:00 / Lena choir 17:30 tomorrow",
    ["Jonas not working tomorrow after all"] = "event Jonas off 2026-12-23",
    -- What children do is in the afternoon.
    ["Theo piano 5:15 Tuesday"] = "event Theo piano 2026-12-29 17:15", ["collect Lena at 5:30 tomorrow"] = "todo collect Lena 2026-12-23 17:30", ["climbing Monday 5:15"] = "event climbing 2026-12-28 17:15",
    ["train to Berlin 6:15 Tuesday"] = "event train to Berlin 2026-12-29 06:15", ["run 6:30 tomorrow"] = "event run 2026-12-23 06:30", ["Theo flight 5:30 Tuesday"] = "event Theo flight 2026-12-29 05:30",
    ["Theo piano 05:15 am Tuesday"] = "event Theo piano 2026-12-29 05:15",
    -- What the shop has, with what it is for.
    ["rice, onions, the cheese Lena likes"] = "shopping rice, onions, the cheese Lena likes nil", ["coffee filters"] = "shopping coffee filters nil",
    ["baking soda and icing sugar for the birthday cake"] = "shopping baking soda, icing sugar for the birthday cake nil", ["printer paper from Staples"] = "shopping printer paper from Staples nil",
    ["sun cream, plasters and wipes for the trip"] = "shopping sun cream, plasters, wipes for the trip nil",
    ["cake for the school party"] = "todo cake for the school party nil",
    ["pizza Friday, Theo swimming at 4"] = "dinner pizza 2026-12-25 / Theo swimming at 4 Friday", ["tyre pressure is 2.5"] = "note tyre pressure is 2.5 nil",
    ["Theo is at grandma's until Sunday"] = "event Theo is at grandma's 2026-12-22>2026-12-27", ["Jonas in Berlin tomorrow"] = "event Jonas in Berlin 2026-12-23", ["Jonas in charge tomorrow"] = "todo Jonas in charge 2026-12-23",
    ["Lena has a stomach bug until Thursday"] = "event Lena has a stomach bug 2026-12-22>2026-12-24", ["I am sick today"] = "event sick 2026-12-22",
    ["a week on Friday school play 6pm"] = "event school play 2027-01-01 18:00", ["Friday week dentist 10:00"] = "event dentist 2027-01-01 10:00", ["dentist Friday week 10:00"] = "event dentist 2027-01-01 10:00",
    ["Jonas nights from Monday til Thursday"] = "event Jonas nights 2026-12-28>2026-12-31",
    ["pick up Theo 15.30"] = "todo pick up Theo 2026-12-22 15:30", ["judo is at 6"] = "event judo 2026-12-22 18:00", ["soccer 5.30"] = "event soccer 2026-12-22 17:30", ["dentist Fri 15.30h"] = "event dentist 2026-12-25 15:30", ["milk 1.50"] = "todo milk 1.50 nil",
    ["Jonas late today, I do bedtime"] = "event Jonas late 2026-12-22 / I do bedtime today", ["school trip Lena 20 Jan 7:45 needs packed lunch"] = "event school trip Lena, needs packed lunch 2027-01-20 07:45",
    ["pancakes for breakfast Saturday"] = "event pancakes for breakfast 2026-12-26", ["lentil soup Monday and Tuesday"] = "dinner lentil soup 2026-12-28 / lentil soup Tue 29 Dec",
    ["Theo packed lunch Friday"] = "event Theo packed lunch 2026-12-25",
    ["haircut Theo next week"] = "todo haircut next week nil", ["holiday next week"] = "event holiday 2026-12-28>2027-01-03",
    ["School starts again 7 January"] = "event School starts again 2027-01-07", ["Helga eye clinic 14.1. 10:30 needs a lift"] = "event Helga eye clinic, needs a lift 2027-01-14 10:30",
    ["Helga rang, she can't make Wednesday"] = "note Helga rang, she can't make Wednesday nil", ["Anna and Tom coming for dinner Saturday"] = "event Anna and Tom coming for dinner 2026-12-26",
  }) do eq(read(text), want, text) end
  local grown = { { id = 6, name = "Jonas Example", short = "Jonas", role = "parent" } }
  eq(FH.capture.parse("Jonas swimming 5:30 Tuesday", { today = "2026-12-22", people = grown }).time, "05:30", "he may swim before work")
  eq(FH.capture.parse("Jonas swimming 4:30 Tuesday", { today = "2026-12-22", people = grown }).time, "16:30", "but not at night")
  eq(table.concat(FH.capture.apart("Emma's birthday party Sunday 3pm, buy a present", { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }), " | "),
    "Emma's birthday party Sunday 3pm | buy a present (Emma's birthday party) by 26.12.", "for whom, and in time")
end

-- Short everyday lines in which nothing says what they are
do
  local function read(text, day)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1], day = day })
    return r.kind .. " " .. (r.kind == "shopping" and table.concat(r.items, ", ") or r.title) .. " " .. tostring(r.date) .. (r.time and " " .. r.time or "") .. (r.repeats and " " .. r.repeats or ""), r
  end
  for text, want in pairs({
    ["fish fingers for dinner"] = "dinner fish fingers 2026-12-22", ["Pasta for dinner."] = "dinner Pasta 2026-12-22", ["buy fish for dinner"] = "shopping fish for dinner nil", ["we need rolls for dinner"] = "shopping rolls for dinner nil",
    ["pasta"] = "shopping pasta nil", ["chips for the party"] = "shopping chips for the party nil",
    ["cellar key is in the blue box"] = "note cellar key is in the blue box nil", ["neighbour has our spare key"] = "note neighbour has our spare key nil", ["restaurant tip: Trattoria Roma"] = "note restaurant tip: Trattoria Roma nil",
    ["idea for summer: camping in Denmark"] = "note idea for summer: camping in Denmark nil", ["book recommendation The Hobbit"] = "note book recommendation The Hobbit nil", ["new wifi password sunflower22"] = "note new wifi password sunflower22 nil",
    ["change the wifi password"] = "todo change the wifi password nil", ["tip the hairdresser"] = "todo tip the hairdresser nil", ["get idea for Theo's costume"] = "todo get idea for Theo's costume nil",
    ["babysitter every other Friday"] = "event babysitter 2026-12-25 biweekly", ["cleaning lady every other Tuesday"] = "event cleaning lady 2026-12-22 biweekly", ["Lena first day at new school 11 January"] = "event Lena first day at new school 2027-01-11",
    ["Pick up cake Saturday 10"] = "todo Pick up cake 2026-12-26 10:00", ["pick up milk"] = "shopping milk nil",
    ["Theo called broccoli tiny trees at dinner"] = "memory Theo called broccoli tiny trees at dinner 2026-12-22", ["quote Theo: clouds are sky pillows"] = "memory quote Theo: clouds are sky pillows 2026-12-22",
    ["Lena got a B in maths"] = "memory Lena got a B in maths 2026-12-22", ["Oskar caught a mouse today"] = "memory Oskar caught a mouse today 2026-12-22",
    ["Theo has a temperature"] = "event Theo has a temperature 2026-12-22", ["Theo off school today"] = "event Theo off school 2026-12-22", ["Jonas off work Friday"] = "event Jonas off work 2026-12-25",
    ["Anna and Tom for dinner Saturday"] = "event Anna and Tom for dinner 2026-12-26", ["neighbours for dinner Saturday"] = "event neighbours for dinner 2026-12-26", ["anna over for dinner friday"] = "event anna over for dinner 2026-12-25", ["Oma for lunch Sunday"] = "event Oma for lunch 2026-12-27",
    ["the Bergers for dinner Sunday"] = "event the Bergers for dinner 2026-12-27", ["bibimbap for dinner Sunday"] = "dinner bibimbap 2026-12-27", ["Shepherd's pie for dinner Friday"] = "dinner Shepherd's pie 2026-12-25",
    ["babysitter Friday until 23:00"] = "event babysitter until 23:00 2026-12-25", ["Lena at Mia's until 18:00"] = "event Lena at Mia's until 18:00 2026-12-22", ["babysitter Friday 19:00 until 23:00"] = "event babysitter 2026-12-25 19:00", ["return books until 18:00 Friday"] = "todo return books 2026-12-25 18:00",
    ["gym class Theo on Mondays"] = "event gym class Theo 2026-12-28 weekly", ["Theo picked up by Jonas on Wednesdays"] = "event Theo picked up by Jonas 2026-12-23 weekly", ["Theo swimming bag every Monday"] = "todo Theo swimming bag 2026-12-28 weekly",
    ["toilet paper asap"] = "shopping toilet paper nil", ["we have no milk left"] = "shopping milk nil", ["a4 paper"] = "shopping a4 paper nil",
    ["Theo lost his jacket"] = "todo Theo lost his jacket nil", ["Jonas called the insurance about the car"] = "todo Jonas called the insurance about the car nil",
  }) do eq((read(text)), want, text) end
  -- "pm" at the end is meant for the beginning, too, where that makes sense.
  for text, want in pairs({
    ["babysitter Friday 7-10pm"] = "19:00-22:00", ["babysitter Friday 9-11pm"] = "21:00-23:00", ["cinema Friday from 7 to 10 pm"] = "19:00-22:00", ["choir Tuesday 7:30-9pm"] = "19:30-21:00",
    ["yoga Tuesday 7.30-8.30pm"] = "19:30-20:30", ["football Saturday 4-5.30pm"] = "16:00-17:30", ["babysitter 7 to 10 pm on 2 January"] = "19:00-22:00", ["theatre 7pm-10pm"] = "19:00-22:00",
    ["Jonas works Monday 8-4pm"] = "08:00-16:00", ["market Saturday 11-2pm"] = "11:00-14:00", ["market Saturday 10-1pm"] = "10:00-13:00", ["market Saturday 11am-2pm"] = "11:00-14:00", ["lunch Saturday 12-2pm"] = "12:00-14:00",
  }) do
    local _, r = read(text)
    eq(r.kind .. " " .. tostring(r.time) .. "-" .. tostring(r.time_to) .. (r.title:find("%d") and " " .. r.title or ""), "event " .. want, text)
  end
  for text, want in pairs({
    ["a loaf of bread"] = "shopping loaf of bread nil", ["a pint of milk"] = "shopping pint of milk nil", ["2 kg potatoes and a bag of carrots"] = "shopping 2 kg potatoes, bag of carrots nil",
    ["a cup of tea with Helga tomorrow"] = "todo a cup of tea with Helga 2026-12-23", ["shoping: tomatos, onions"] = "shopping tomatos, onions nil", ["pharmacy: collect Theo's inhaler"] = "todo pharmacy: collect Theo's inhaler nil",
    ["swimming pool Sunday with the kids"] = "event swimming pool with the kids 2026-12-27", ["dentist thursday in two weeks"] = "event dentist 2027-01-07", ["dentist in 3 weeks on monday 9:00"] = "event dentist 2027-01-11 09:00",
    ["Lena has swimming on Fridays from now on, bring towel"] = "event Lena has swimming, bring towel 2026-12-25 weekly",
  }) do eq((read(text)), want, text) end
  eq(select(2, read("vaccination Theo next week")).hint, "No day is said, so it is on the Monday of that week for now.", "said, not done in silence")
  local function hints(text)
    local _, r = read(text)
    return tostring(r.dish) .. " " .. tostring(r.books) .. " " .. tostring(r.thing)
  end
  eq(hints("spaghetti") .. " / " .. hints("dentist") .. " / " .. hints("dishes") .. " / " .. hints("bike pump"), "true nil true / nil true nil / nil nil nil / nil nil true", "a dinner, something with a day, a chore, or a thing to buy")
  local letter = "Dear parents, the climbing club closes at 16:00 on Fridays from now on, please bring 15 euros for the new ropes by 11 January and tell us whether your child takes part in the trip to the big hall in spring"
  eq((read(letter)):match("^%S+") .. " " .. tostring(select(2, read(letter)).repeats), "note nil", "a letter is kept with every word, and is no rhythm")
  -- Under a day of the plan
  eq((read("friday dentist 9:00", "2026-12-22")), "event dentist 2026-12-25 09:00", "the day that is named")
  eq((read("pasta", "2026-12-25")), "dinner pasta 2026-12-25", "what there is that day")
  eq((read("fish fingers for dinner", "2026-12-25")), "dinner fish fingers 2026-12-25", "and so said")
  eq((read("rice", "2026-12-25")), "shopping rice nil", "nobody eats only that")
  eq((read("Christmas Eve at Helga's", "2026-12-25")), "event Christmas Eve at Helga's 2026-12-24", "its own day comes before the one it is typed under")
end

-- Who takes a child in turns, and several days again and again (src/19-rounds.lua) --------------------
do
  local ALL = { { id = 1, name = "Mira Example", birthday = "1985-01-01" }, { id = 2, name = "Jonas Example" }, { id = 3, name = "Theo Example", birthday = "2020-05-02" }, { id = 4, name = "Lena Example", birthday = "2015-05-02" }, { id = 5, name = "Helga Example" } }
  local function said(text)
    local r = FH.capture.parse(text, { today = "2026-12-22", people = ALL, me = ALL[1] })
    return table.concat({ r.kind, r.title, r.person_name and r.person_name:match("^%S+") or "-", r.with or "-", r.date or "-", r.time or "-", r.ends_on or "-", r.repeats or "-", r.until_day or "-" }, "|"), r
  end
  local swim = "event|%s|Theo|in turns with Mira, Jonas|2026-12-22|16:00|-|weekly|-"
  for _, line in ipairs({ "Theo swimming every tuesday 16:00, Mira and Jonas take turns", "Theo swimming every tuesday 16:00 with Mira and Jonas in turns", "Swimming every tuesday 16:00 Theo, Mira and Jonas take turns driving",
      "Theo swimming every tuesday 16:00, Mira and Jonas alternate", "Theo swimming every tuesday 16:00, me and Jonas take turns driving him", "Theo swimming every Tuesday 16:00, Mira in turns with Jonas",
      "Theo swimming in turns with Mira and Jonas every Tuesday 16:00", "Mira and Jonas take turns driving Theo to swimming every Tuesday 16:00" }) do
    local got, r = said(line)
    eq(got, swim:format(r.title), line)
    truthy(r.title:lower():gsub("theo ", "") == "swimming", line .. ": " .. r.title)
    eq(r.hint, nil, line .. " asks nothing")
  end
  eq((said("Lena choir every Thursday 17:00, Jonas and Helga take turns taking her")), "event|Lena choir|Lena|in turns with Jonas, Helga|2026-12-24|17:00|-|weekly|-", "the grown-ups take turns")
  eq((said("Theo swimming every tuesday 16:00, Mira, Jonas and Helga take turns")):match("in turns[^|]*"), "in turns with Mira, Jonas, Helga", "three of them")
  local _, once = said("Theo swimming, Mira and Jonas take turns")
  truthy(once.hint:find("How often?", 1, true), "without a rhythm it asks")
  -- A chore of the two stays one, also one about a child.
  eq((said("Lena and Theo take turns emptying the dishwasher every day")), "todo|emptying the dishwasher|Lena|in turns with Theo|2026-12-22|-|-|daily|-", "a chore of the children")
  eq((said("dishwasher every day, Theo, Mira and Jonas take turns")), "todo|dishwasher|Theo|in turns with Mira, Jonas|2026-12-22|-|-|daily|-", "a chore of three")
  eq((said("Lena, Jonas and Mira in turns dishwasher every day")), "todo|dishwasher|Lena|in turns with Jonas, Mira|2026-12-22|-|-|daily|-", "also when a child is one of them and comes first")
  eq((said("bath for Theo every Sunday, Mira and Jonas take turns")), "todo|bath for Theo|Mira|in turns with Jonas|2026-12-27|-|-|weekly|-", "a job for the two")
  eq((said("Mira and Jonas take turns putting Theo to bed every day")), "todo|putting Theo to bed|Mira|in turns with Jonas|2026-12-22|-|-|daily|-", "and another one")

  eq((said("Lena sets the table every day in turns with Theo")), "todo|set the table|Lena|in turns with Theo|2026-12-22|-|-|daily|-", "named apart")

  -- Blocks of days.
  eq((said("Jonas night duty 4 Jan to 7 Jan every 3 weeks")), "event|Jonas night duty|Jonas|-|2027-01-04|-|2027-01-07|three_weekly|-", "four days every three weeks")
  eq((said("Jonas nights mon-thu every 3 weeks")), "event|Jonas nights|Jonas|-|2026-12-28|-|2026-12-31|three_weekly|-", "by their weekdays")
  eq((said("Lena at Helga's every other weekend")), "event|Lena at Helga's|Lena|-|2026-12-26|-|2026-12-27|biweekly|-", "Saturday to Sunday")
  eq((said("away every weekend")), "event|away|-|-|2026-12-26|-|2026-12-27|weekly|-", "nobody's to do")
  eq((said("Theo football every weekend")), "event|Theo football|Theo|-|2026-12-26|-|-|weekly|-", "one match")
  eq((said("clean the flat every weekend")), "todo|clean the flat|-|-|2026-12-26|-|-|weekly|-", "a job is one day")
  eq((said("Lena piano 16:00 every week from 5 Jan to 23 Mar")), "event|Lena piano|Lena|-|2027-01-05|16:00|-|weekly|2027-03-23", "longer than its rhythm is an end")
  eq((said("Lena swim camp every day from 4 January to 8 January 9:00")), "event|Lena swim camp|Lena|-|2027-01-04|09:00|-|daily|2027-01-08", "every day as before")

  -- Two weekdays with an hour each.
  for _, line in ipairs({ "Theo judo tue 17:00 and thu 16:30 every week", "judo every tuesday 17:00 and thursday 16:30 Theo", "Theo judo tuesdays 17:00 and thursdays 16:30", "Theo judo every tue 17:00, every thu 16:30" }) do
    local got, r = said(line)
    local second = r.more and #r.more == 1 and FH.capture.parse(r.more[1], { today = "2026-12-22", people = ALL, me = ALL[1], single = true }) or {}
    eq(got:match("|(2026.+)$") .. " " .. tostring(second.date) .. " " .. tostring(second.time) .. " " .. tostring(second.repeats), "2026-12-22|17:00|-|weekly|- 2026-12-24 16:30 weekly", line)
  end
end

do -- What somebody says: "we need to buy milk", two people on one day, medicine with its times
  local function parse(text, more)
    local opts = { today = "2026-12-22", people = PEOPLE, me = PEOPLE[1] }
    for k, v in pairs(more or {}) do opts[k] = v end
    return FH.capture.parse(text, opts)
  end
  local function many(read)
    local out = { read.kind .. " " .. (read.title or "") .. " " .. (read.date or "-") .. " " .. (read.time or "-") .. " " .. (read.repeats or "-") }
    for _, part in ipairs(read.more or {}) do out[#out + 1] = type(part) == "table" and part.kind .. " " .. part.title .. " " .. (part.date or "-") .. " " .. (part.time or "-") .. " " .. (part.repeats or "-") or part end
    return table.concat(out, " | ")
  end
  for text, want in pairs({ ["we need to buy milk"] = "milk", ["need to buy milk and eggs"] = "milk, eggs", ["we have to buy milk"] = "milk", ["must get milk"] = "milk", ["remember to buy bin bags"] = "bin bags",
      ["we need to buy light bulbs"] = "light bulbs", ["we have no more butter"] = "butter", ["We have no milk"] = "milk", ["there is no bread"] = "bread", ["there's no bread left"] = "bread",
      ["last roll of toilet paper"] = "toilet paper", ["Theo's juice"] = "Theo's juice" }) do
    local read = parse(text)
    eq(read.kind .. " " .. table.concat(read.items or {}, ", "), "shopping " .. want, text)
  end
  for text, want in pairs({ ["we need to buy a present for Emma"] = "todo", ["we need to get the car fixed"] = "todo", ["must get up early"] = "todo", ["there is no school on Friday"] = "event",
      ["we have no plans saturday"] = "todo", ["there is no hot water"] = "todo", ["we need to talk"] = "todo" }) do eq(parse(text).kind, want, text) end
  eq(parse("there is no more bread", { kind = "shopping" }).items[1], "bread", "and so when she says that it is for the list")
  eq(many(parse("9 Jan Theo judo 10:00, Lena drums 13:00")), "event Theo judo 2027-01-09 10:00 - | event Lena drums 2027-01-09 13:00 -", "one day in front of both")
  eq(many(parse("Saturday Lena drums 9 and Theo judo 11")), "event Lena drums 2026-12-26 09:00 - | event Theo judo 2026-12-26 11:00 -", "times without minutes")
  eq(many(parse("Theo football 9 and Lena climbing 11", { day = "2026-12-26" })), "event Theo football 2026-12-26 09:00 - | event Lena climbing 2026-12-26 11:00 -", "typed under a day of the Week")
  eq(parse("Dentist 9:00 and bring the card Friday").more, nil, "one appointment")
  eq(many(parse("Theo antibiotics 8am and 8pm until 30 Dec")), "todo Theo antibiotics 2026-12-22 08:00 daily | todo Theo antibiotics 2026-12-22 20:00 daily", "every day until then, once for each time")
  eq(many(parse("Theo antibiotics morning and evening until Wednesday")), "todo Theo antibiotics morning and evening 2026-12-22 - daily", "and with words")
  eq(parse("idea: scooter for Theo's birthday").kind, "gift_idea", "an idea for somebody")
  eq(parse("phone number plumber 030 1234567").kind, "note", "a number to keep")
  eq(parse("back to school 11 January").kind, "event", "it happens that day")
  eq(parse("Kellers for lunch Sunday").kind, "event", "guests")
  eq(tostring(parse("Kellers for dinner Saturday").may_be_guests) .. tostring(parse("Burgers for dinner Saturday").may_be_guests), "truenil", "guests, perhaps")
  -- Somebody has to make it, and nobody is asked to lunch.
  for text, want in pairs({ ["packed lunch for Lena tomorrow"] = "todo", ["make Lena's lunch tomorrow"] = "todo", ["lunch boxes for tomorrow"] = "todo", ["make packed lunch for Theo Friday"] = "todo",
      ["lunch with Helga Sunday"] = "event", ["lunch at Helga's Sunday"] = "event", ["School trip Friday, bring a packed lunch"] = "event",
      -- A part of the day makes no difference.
      ["babysitter tomorrow night"] = "event", ["Friday afternoon babysitter"] = "event", ["piano tuner Friday afternoon"] = "event", ["clean the kitchen Friday afternoon"] = "todo",
      -- What was, and what is still to be done.
      ["funny thing Theo said: are clouds heavy?"] = "memory", ["Theo's joke: why did the chicken cross the road"] = "memory", ["Jonas burnt the pancakes and we ate them anyway"] = "memory",
      ["what a day, everyone ill and we watched films in bed"] = "memory", ["we got lost on the way to the lake and found a great cafe"] = "memory", ["best day of the holidays so far"] = "memory",
      ["Lovely evening, we all played cards until ten"] = "memory", ["Theo lost his jacket"] = "todo", ["Theo fell, call Helga"] = "todo", ["we got a letter from the school"] = "todo" }) do eq(parse(text).kind, want, text) end
  eq(tostring(parse("we got lost on the way to the lake").guess), "true", "with the way back to a to-do")
  eq(many(parse("feed the neighbours' cat 24 to 30 December")) .. " " .. tostring(parse("feed the neighbours' cat 24 to 30 December").until_day), "todo feed the neighbours' cat 2026-12-24 - daily 2026-12-30", "each of these days")
  eq(many(parse("Jonas swapped, works Saturday instead of Sunday")), "event Jonas works 2026-12-26 - -", "the day that comes")
  local swap = parse("Jonas swapped shift with Karin, works Sunday")
  eq(many(swap) .. " / " .. tostring(swap.note), "event Jonas works 2026-12-27 - - / Jonas swapped shift with Karin, works Sunday", "with whom stands with it")
  eq(many(parse("eye clinic is at 11:00 not 10:00")), "event eye clinic 2026-12-22 11:00 -", "not is instead of")
  -- Once a month, wherever the name and the hour stand.
  for line, want in pairs({ ["pay rent first of the month Mira"] = "todo pay rent 2027-01-01 monthly Mira", ["pay rent 1st of the month Mira"] = "todo pay rent 2027-01-01 monthly Mira", ["pay rent 15th of the month Mira"] = "todo pay rent 2027-01-15 monthly Mira",
    ["pay rent monthly on the first Mira"] = "todo pay rent 2027-01-01 monthly Mira", ["pay childminder last day of the month"] = "todo pay childminder 2026-12-31 monthly nil", ["pay childminder last day of the month Mira"] = "todo pay childminder 2026-12-31 monthly Mira",
    ["book club last Thursday of the month 19:00 Mira"] = "event book club 2026-12-31 month_last Mira", ["pay childminder 1st and 15th of the month"] = "todo pay childminder 2027-01-01 monthly nil", ["pay rent end of the month Mira"] = "todo pay rent 2026-12-31 nil Mira",
    ["pay the bill by the last day of the month Mira"] = "todo nil" }) do
    local read = parse(line)
    if want == "todo nil" then eq(read.repeats, nil, "a deadline is no rhythm: " .. line)
    else eq(table.concat({ read.kind, read.title, tostring(read.date), tostring(read.repeats), tostring(read.person_name):match("^%S+") }, " "), want, line) end
  end
  for line, want in pairs({ ["bins out Wednesday evenings Jonas"] = "bins out (evening) 2026-12-23 weekly Jonas -", ["yoga Mira Mondays 19:30 weekly"] = "yoga Mira 2026-12-28 weekly Mira -", ["Lena dishwasher Mondays, Theo Tuesdays"] = "dishwasher 2026-12-28 weekly Lena dishwasher every tuesday Theo",
    ["school run Mon Wed Mira, Tue Thu Fri Jonas"] = "school run 2026-12-23 weekly Mira school run every tue, thu and fri Jonas", ["car tyres every April and October"] = "car tyres 2027-04-01 yearly nil car tyres every year in October", ["hoover every Saturday, one week Lena, next week Theo"] = "hoover 2026-12-26 weekly Lena -",
    ["Theo reading every school night"] = "Theo reading 2026-12-22 weekdays Theo -" }) do
    local read = parse(line)
    eq(table.concat({ read.title, read.date, tostring(read.repeats), tostring(read.person_name):match("^%S+"), (read.more or {})[1] or "-" }, " "), want, line)
  end
  eq(parse("hoover every Saturday, one week Lena, next week Theo").with, "in turns with Theo", "week by week")
  eq(#(parse("pay childminder 1st and 15th of the month").more or {}), 1, "two days are two entries")
  local twice = parse("antibiotics Theo every day at 8:00 and 20:00 for 7 days")
  eq(twice.title .. " " .. twice.time .. " " .. twice.until_day .. " +" .. FH.util.trim(twice.more[1]), "antibiotics 08:00 2026-12-28 +antibiotics Theo every day at 20:00 for 7 days", "twice a day is two entries")
  eq(parse("babysitter for Lena and Theo Friday 19:00").title, "babysitter", "no word is left hanging")
  eq(#parse("eye drops Lena every day at 8:00, 14:00 and 20:00 for 5 days").more, 2, "three times")
  eq(parse("judo every Tuesday 16:00 to 17:00").more, nil, "an end is no second one")
  eq(parse("sweep every Thursday Lena").kind, "todo", "a bare chore")
  -- Written in a short month, the last day is that of this month, and counted from a 31st.
  local short = parse("pay childminder every last day of the month", { today = "2027-02-02" })
  eq(tostring(short.date) .. " " .. tostring(short.counts_from), "2027-02-28 2027-01-31", "not a month later")
  eq(FH.dates.next_round(short.counts_from, "monthly", "2027-03-01"), "2027-03-31", "and the 31st after that")
  eq(parse("pay rent on the 30th every month", { today = "2027-02-20" }).date, "2027-02-28", "the 30th as well")
  eq(parse("pay rent on the 31st of every month from March", { today = "2027-02-02" }).date, "2027-03-31", "from March is from March")
  -- For a while only.
  for line, want in pairs({ ["feed the rabbits every day for a week"] = "feed the rabbits 2026-12-22 2026-12-28", ["feed the rabbits every day for two weeks"] = "feed the rabbits 2026-12-22 2027-01-04", ["water the plants every day this week"] = "water the plants 2026-12-22 2026-12-27",
    ["every day this week water the plants"] = "water the plants 2026-12-22 2026-12-27", ["feed the rabbits every day next week"] = "feed the rabbits 2026-12-28 2027-01-03", ["feed the rabbits every day over the weekend"] = "feed the rabbits 2026-12-26 2026-12-27",
    ["bins every thursday this month"] = "bins 2026-12-24 2026-12-31", ["bins every thursday next month"] = "bins 2027-01-07 2027-01-31", ["Theo antibiotic 3 times a day for a week"] = "Theo antibiotic 3 times a day 2026-12-22 2026-12-28",
    ["practise piano every day for the next 2 weeks"] = "practise piano 2026-12-22 2027-01-04", ["feed the rabbits every day for a month"] = "feed the rabbits 2026-12-22 2027-01-20", ["feed the rabbits every day starting next week"] = "feed the rabbits 2026-12-28 nil" }) do
    local read = parse(line)
    eq(read.title .. " " .. tostring(read.date) .. " " .. tostring(read.until_day), want, line)
  end
  -- They change by the week.
  for line, want in pairs({ ["Set the table every day, one week Lena, one week Jonas"] = "Set the table daily week", ["Set the table every day Lena and Jonas alternate weeks"] = "Set the table daily week",
    ["Dishes daily, Lena one week, Jonas the next"] = "Dishes daily week",
    ["Unload the dishwasher every day alternating weekly between Lena and Jonas"] = "Unload the dishwasher daily week",
    ["Dishes every day, Lena one week and Jonas the next, from 4 January"] = "Dishes daily week", ["Dishes every evening, Lena and Jonas in turns, a week each"] = "Dishes (evening) daily week",
    ["Vacuum, Lena and Jonas take turns every week"] = "Vacuum weekly nil", ["Vacuum every Saturday, Lena and Jonas alternate weeks"] = "Vacuum weekly nil", ["Dishes every day, Lena and Jonas take turns"] = "Dishes daily nil" }) do
    local read = parse(line)
    eq(read.title .. " " .. tostring(read.repeats) .. " " .. tostring(read.turns_by), want, line)
    eq(read.with, "in turns with Jonas", line .. ": in turns")
  end
  eq(parse("Bins alternate weeks").repeats, "biweekly", "alternate weeks, of nobody")
  eq(parse("Cooking every day Mira, Jonas, Lena, Theo take turns").with, "in turns with Jonas, Lena, Theo", "four, without an and")
  eq(parse("Car service every 12 months").repeats, "yearly", "a year")
  local fridge = parse("Clean the fridge every 2 months on the first Saturday")
  eq(fridge.title .. " " .. FH.dates.weekday(fridge.date) .. " " .. tostring(tonumber(fridge.date:sub(9)) < 8), "Clean the fridge 6 true", "its first time")
  truthy(tostring(fridge.hint):find("Only the first time is on a Saturday", 1, true), "and that is said")
  -- In the order that the list under Repeats has.
  for line, want in pairs({ ["Tidy room Lena every month on the first Saturday"] = "Tidy room month_weekday 2027-01-02", ["Cut claws monthly on the last Sunday"] = "Cut claws month_last 2026-12-27" }) do
    local read = parse(line)
    eq(read.title .. " " .. tostring(read.repeats) .. " " .. tostring(read.date), want, line)
  end
  for _, words in ipairs({ "in term time", "during term", "term time only", "only during term time" }) do
    local read = parse("Tidy desk Lena every Friday " .. words)
    eq(read.title .. " " .. tostring(read.school_days) .. " " .. tostring(read.hint), "Tidy desk true nil", words)
  end
  eq(parse("Tidy desk Lena every Friday during term break").school_days, nil, "that is another thing")
  truthy(tostring(parse("feed the rabbits every day while we are at the lake").hint):find("No end is set", 1, true), "an end nobody knows is asked for")
  eq(many(parse("Theo cough syrup every day until 30 december Mira")):match("^(.-) 2026") .. " " .. tostring(parse("Theo cough syrup every day until 30 december Mira").person_name), "todo Theo cough syrup Mira Example", "the last name does it")
end

H.finish()
