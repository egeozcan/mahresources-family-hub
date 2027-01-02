// Recipes to Google Tasks: each a task in the list "Shopping", each of its ingredients a subtask. It is loaded after
// family-hub.js, by pages with the button for it (env.google in src/35-ui.lua). The browser of whoever presses the button
// asks Google for access and sends the tasks itself: nothing of her account gets to the hub, and the access is kept in
// this page only, until it is left. Nothing is asked of Google before she presses.
(() => {
  'use strict';
  const hub = window.FamilyHub;
  const root = document.querySelector('.fh-hub');
  if (!hub || !root) return;
  const SCRIPT = 'https://accounts.google.com/gsi/client';
  const SCOPE = 'https://www.googleapis.com/auth/tasks';
  const TASKS = 'https://tasks.googleapis.com/tasks/v1';
  const LIST = 'Shopping';
  const LABEL = 'Send to Google Tasks';
  const WAITS = [2, 4, 8, 16, 32]; // seconds, when Google asks to slow down: it counts by the minute

  const LOST = 'The connection to Google was lost.';
  const buttons = () => root.querySelectorAll('[data-fh-google]');
  const sentence = (names) => (names.length > 1 ? `${names.slice(0, -1).join(', ')} and ${names.at(-1)}` : names[0]);

  let busy = false;
  let access = null; // { token, until }
  // What is being sent: { list, lines, done, titles, bare }. Each line is { title, under }, where `under` is the line of its
  // recipe, or null. A line that is there has its `id`, and that of a recipe the `last` one below it.
  let sending = null;
  let waits = false;

  // The page may have been drawn again in between, so the button is told each time how it stands.
  function draw() {
    const on = `${sending?.done} of ${sending?.lines.length}…`;
    for (const button of buttons()) {
      button.textContent = !busy ? (sending ? 'Send the rest' : LABEL) : !sending ? 'Asking Google…' : `${waits ? 'Waiting for Google,' : 'Sending'} ${on}`;
      if (busy) button.setAttribute('aria-disabled', 'true');
      else button.removeAttribute('aria-disabled');
    }
  }

  // ---- Her access ------------------------------------------------------------
  let loading = null;
  function load() {
    loading ??= new Promise((resolve, reject) => {
      const script = Object.assign(document.createElement('script'), { src: SCRIPT });
      script.addEventListener('load', resolve);
      script.addEventListener('error', () => {
        loading = null;
        script.remove();
        reject(new Error(LOST));
      });
      document.head.append(script);
    });
    return loading;
  }

  async function signIn(client) {
    if (access?.until > Date.now()) return;
    await load();
    const { oauth2 } = window.google.accounts;
    access = await new Promise((resolve, reject) => {
      oauth2.initTokenClient({
        client_id: client,
        scope: SCOPE,
        prompt: '', // Or it asks for the account each time.
        callback: (answer) => {
          if (answer.error || !oauth2.hasGrantedAllScopes(answer, SCOPE)) reject(new Error('Google did not get your permission.'));
          else resolve({ token: answer.access_token, until: Date.now() + (Number(answer.expires_in) - 60) * 1000 });
        },
        error_callback: ({ type }) => reject(new Error(type === 'popup_failed_to_open' ? "Your browser blocked Google's window. Press the button once more." : "Google's window was closed.")),
      }).requestAccessToken();
    });
  }

  // One request to the Tasks API. Throws a sentence for her when it did not work.
  async function ask(method, path, body) {
    for (let tried = 0; ; tried++) {
      const response = await fetch(TASKS + path, {
        method,
        headers: { Authorization: `Bearer ${access.token}`, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
        signal: AbortSignal.timeout(20000),
      }).catch(() => null);
      const answer = await response?.json().catch(() => null);
      if (!answer) throw new Error(LOST);
      if (response.ok) return answer;
      const reason = answer.error?.errors?.[0]?.reason ?? '';
      if ((response.status === 429 || /rateLimit/i.test(reason)) && tried < WAITS.length) {
        waits = true;
        draw();
        await new Promise((go) => { setTimeout(go, WAITS[tried] * 1000); });
        waits = false;
        draw();
        continue;
      }
      if (response.status === 401) {
        access = null;
        throw new Error('Google wants you to sign in again.');
      }
      if (reason === 'accessNotConfigured') throw new Error('The Google Tasks API is not enabled for the client ID of this hub. An administrator can enable it in the Google Cloud console.');
      throw new Error('Google did not accept the next one.');
    }
  }

  // ---- What is sent ----------------------------------------------------------
  // What is ticked in the form of the button, or its one recipe, as the op takes it.
  function ticked(button) {
    if (button.dataset.fhGoogleRecipe) return { picks: [button.dataset.fhGoogleRecipe] };
    const fields = new FormData(button.form);
    const picks = fields.getAll('picks[]');
    return { picks, ...Object.fromEntries(picks.map((one) => [`eat_${one}`, fields.get(`eat_${one}`) ?? ''])) };
  }

  async function gather(args) {
    const response = await fetch(`${document.querySelector('script[data-api]').dataset.api}/do`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content ?? '' },
      body: JSON.stringify({ op: 'recipes_tasks', ...args }),
    }).catch(() => null);
    const answer = await response?.json().catch(() => null);
    if (!answer?.ok) throw new Error(answer?.error || 'The connection to the hub was lost.');
    const lines = answer.tasks.flatMap(({ title, items }) => {
      const recipe = { title, under: null };
      return [recipe, ...items.map((item) => ({ title: item, under: recipe }))];
    });
    return { list: null, lines, done: 0, titles: answer.tasks.map(({ title }) => title), bare: answer.bare ?? [] };
  }

  async function theList() {
    const { items = [] } = await ask('GET', '/users/@me/lists');
    return items.find(({ title }) => title.trim().toLowerCase() === LIST.toLowerCase()) ?? ask('POST', '/users/@me/lists', { title: LIST });
  }

  async function sendAll() {
    sending.list ??= await theList();
    let before = null; // The recipe before this one: without `previous` a new task is the first.
    for (const [n, line] of sending.lines.entries()) {
      const { under } = line;
      if (n >= sending.done) {
        const place = new URLSearchParams();
        if (under) place.set('parent', under.id);
        const previous = under ? under.last : before?.id;
        if (previous) place.set('previous', previous);
        line.id = (await ask('POST', `/lists/${encodeURIComponent(sending.list.id)}/tasks?${place}`, { title: line.title })).id;
        if (under) under.last = line.id;
        sending.done = n + 1;
        draw();
      }
      if (!under) before = line;
    }
  }

  const stay = (event) => event.preventDefault();
  async function press(button) {
    const args = sending ? null : ticked(button);
    if (args && !args.picks.length) {
      hub.say('Tick a recipe first.', { bad: true });
      return;
    }
    busy = true;
    draw();
    try {
      // First of all, and with nothing to wait for before it: browsers open a window only right after a press.
      await signIn(button.dataset.fhGoogle);
      sending ??= await gather(args);
      draw();
      window.addEventListener('beforeunload', stay);
      await sendAll();
      const { titles, bare, list } = sending;
      sending = null;
      hub.say(`${titles.length > 3 ? `${titles.length} recipes` : sentence(titles)} ${titles.length > 1 ? 'are' : 'is'} in Google Tasks now, in the list “${list.title}”.`
        + (bare.length ? ` ${sentence(bare)} ${bare.length > 1 ? 'have' : 'has'} no ingredients yet and ${bare.length > 1 ? 'were' : 'was'} not sent.` : ''));
    } catch (error) {
      if (!sending?.done) sending = null;
      hub.say(`${sending ? `${sending.done} of ${sending.lines.length} are in Google Tasks.` : 'Nothing was sent.'} ${error.message}`, { bad: true });
    } finally {
      window.removeEventListener('beforeunload', stay);
      busy = false;
      draw();
    }
  }

  root.addEventListener('click', ({ target }) => {
    const button = target.closest('[data-fh-google]');
    if (button && !busy) press(button);
  });
  document.addEventListener('fh:refreshed', draw);
})();
