# Recipes to Google Tasks

The hub puts what recipes need on its own shopping list. Some of the family shop with Google Tasks. With this, Mira
ticks recipes and sends them there: each recipe is a task, and each of its ingredients a subtask.

Settled before the start: everybody uses their own Google account, signs in in the browser, and the recipes go into a list
named "Shopping". The host needs no change.

## What she sees

| Where | What | What comes of it |
| --- | --- | --- |
| Shopping, "From recipes" | Recipes and planned dinners to tick, for how many each, and "Send to Google Tasks" beside "Show what they need" | One task per recipe, one subtask per ingredient, in the order of the recipe |
| Week, "Which day for …?" ("Or without a day:") | "Send to Google Tasks" beside "Put its ingredients on the list" | The same for that recipe, with the amounts as written |

- Every ingredient goes, also salt and what is usually at home. There is nothing to untick, and what two recipes need is in both. The hub's own list does not change.
- Amounts are those for the number of people, as on the Week page. "2 onions, chopped" is "2 onions".
- The list "Shopping" is used when there is one, in capitals or not, and created when there is none.
- A recipe without ingredients is not sent, and the message names it.
- The button counts while it sends, and at the end the hub says what is in Google Tasks.
- Sent again, a recipe is there again. There is no Undo in the hub: she deletes the task in Google Tasks.
- Without a client ID in the settings there is no button, and nothing is loaded from Google.

Google's access lasts about an hour and is kept in the memory of that page only. Its permission covers all of her tasks, because there is no
narrower one for writing.

## When something goes wrong

| Case | What happens |
| --- | --- |
| Window closed, or access refused | "Nothing was sent." The button works again |
| The browser blocks the window | "Your browser blocked Google's window. Press the button once more." |
| Google asks to slow down (429, or 403 for a rate limit) | It waits 2, 4, 8, 16 and 32 seconds and goes on |
| Connection lost, access ended, or another error midway | "9 of 27 are in Google Tasks." The button becomes "Send the rest" and goes on there. When only Google's answer was lost, that one ingredient can be there twice |
| She leaves the page while it sends | The browser asks first |

## How it is built

- `src/00-manifest.lua`: the setting `google_client_id`. No capability more, so nothing to approve, and no new version, because setup writes nothing new.
- `src/65-from-recipes.lua`: the op `recipes_tasks`, which only answers with the tasks, and `F.google_html`, which draws the button.
- `src/50-week.lua`: the button for one recipe. `src/35-ui.lua`: loads the script on pages with the button.
- `public/family-hub-google.js`: Google's sign-in, the list, and the tasks one after the other, with `parent` and `previous`, because Google puts a new task first otherwise.

The browser talks to Google and the server does not. So the hub holds no secret and no access to anybody's account.

## Done means

With a made-up Google, ticking two recipes and a planned dinner for given numbers of people creates exactly these three tasks in "Shopping", each with
all its ingredients as subtasks in order. Without a client ID no page shows a button or contacts Google.

## Not planned

Ticks that come back from Google Tasks, days for the tasks, another list, and sending the hub's own shopping list.

## Steps

- [x] All suites before the change, and what fails already
- [x] Setting, op and buttons, with Lua tests
- [x] The script, with end-to-end tests
- [x] README, user guide, architecture, and this plan
- [x] All suites again, commit and push
- [x] Review

## Review

What is there does what "Done means" says, in `tests/lua/from_recipes_test.lua` and `tests/e2e/google-tasks.spec.ts`. What came up on the way:

- **The accounts window asked each time which account it is.** Google's script does that unless it is given an empty `prompt`. It is now, and Google asks only where it has to.
- **The message covered the button that goes on from there.** On a phone with many recipes the two buttons stick to the lower edge, and so does "9 of 27 are in Google Tasks." While such a message shows, the buttons stand above it.
- **The items of a plan carry a field besides their lines**, with which the browser gets an object and no list. The op copies the lines.
- **Two entries on one day of the month calendar** had links of 19.5 pixels, right above each other. That was there before, and the accessibility spec found it only in weeks when its dates fall into the month that is shown. They are 24 pixels high now, and the spec goes to that month.

One test failed when the whole suite ran, before this change as after it, and passed alone: `week.spec.ts`, "the day chosen for a daily chore goes for all of
its menu". It was the last of its file, looks at a week more than a year ahead, and met some fifty series there that the tests before it had left. With these the server takes
five seconds for that week, and the browser more than two to put the page in place (`importNode` in `refresh`), so the message came after the ten seconds of the
test. It is the first of its file now. The page itself is as it was: this week's takes the server less than a second in the same hub.

Google's own script was tried as well, outside the repository and with made-up answers of Google: closing the window, refusing, and giving access do what the specs say.

Not tried, because it needs somebody's account and client ID:

- Signing in and sending to the real Google Tasks.
- Whether Google takes the address of a given hub as an "Authorized JavaScript origin". It wants https and a public domain name.
- How many tasks a minute Google takes. Its page on limits speaks of 30 writes a minute and user, so more than two or three recipes at once may have to wait for up to a minute.
