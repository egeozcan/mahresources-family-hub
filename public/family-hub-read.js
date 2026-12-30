// The browser half of reading with AI: letters, cards and receipts, and recipes, shopping and
// dinners from them. It is loaded after family-hub.js, by pages that show one of these buttons or
// something that was read (env.reads in src/35-ui.lua). What goes to an AI, and when, is the
// host's window; this file starts it with mahAgent.run and shows what came back.
(() => {
  const hub = window.FamilyHub;
  const root = document.querySelector('.fh-hub');
  if (!hub || !root) return;
  const script = document.querySelector('script[data-api]');

  // One of the hub's own endpoints, such as 'reading'. Throws a sentence for her when it did not work;
  // `lost` when there was no answer.
  async function post(name, body) {
    const response = await fetch(`${script.dataset.api}/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content ?? '' },
      body: JSON.stringify(body),
    }).catch(() => null);
    if (!response || [502, 503, 504].includes(response.status)) throw Object.assign(new Error('The connection was lost. Try again.'), { lost: true });
    const answer = await response.json().catch(() => null);
    if (!response.ok || !answer) throw new Error(answer?.error || 'The server did not accept that. Reload the page and try again.');
    return answer;
  }

  // ---- Letters, cards and receipts: the way in and the check page --------------

  // ---- Recipes, shopping from them, and ideas for dinner ------------------------
  // What an AI is asked goes through the host's window, which shows it and sends it only when she says so. Returns what the
  // task made of the answer, or null when she closed the window. The window says itself what went wrong there.
  async function ask(task, what) {
    const { status, result } = await window.mahAgent.run(`family-hub:${task}`, what);
    if (status === 'expired') throw new Error('That took too long. Try again.');
    return status === 'done' ? result : null;
  }
  // The id of a reading in the address, so that it is there again after a reload; null takes it out.
  function inAddress(name, id) {
    const url = new URL(location.href);
    if (id) url.searchParams.set(name, id);
    else url.searchParams.delete(name);
    history.replaceState(null, '', url);
  }
  const element = (tag, props = {}, ...inside) => {
    const el = Object.assign(document.createElement(tag), props);
    el.append(...inside);
    return el;
  };
  const isPicture = (file) => file.type.startsWith('image/') || /\.hei[cf]$/i.test(file.name);

  // Filling in a form from what was read. The server hands over the fields as data (data-fh-reading); they are set as
  // values and nothing else. What was filled in is kept on this device beside the words of the form, so that the marks and
  // the way back are there after a reload: { id, before, after, now, out, bare }. `now` is what stands there, for what no
  // draft keeps; `out` when she took it out again; `bare` when she wants none of the photos.
  const records = new Map();
  const recordOf = (form) => `family-hub-read:${form.id}`;
  function record(form, value) {
    const at = recordOf(form);
    try {
      if (value === undefined) return JSON.parse(localStorage.getItem(at)) ?? records.get(at) ?? null;
      if (value) localStorage.setItem(at, JSON.stringify(value));
      else localStorage.removeItem(at);
    } catch { /* a browser that keeps nothing: then until the page goes */ }
    if (value) records.set(at, value);
    else if (value === null) records.delete(at);
    return value ?? records.get(at) ?? null;
  }
  const FIELDS = ['name', 'ingredients', 'servings', 'how', 'link', 'prep_minutes', 'cook_minutes', 'meal'];
  const valuesOf = (form) => Object.fromEntries(FIELDS.filter((name) => form.elements[name]).map((name) => [name, form.elements[name].value]));
  // What a field had when the page came.
  const blankOf = (el) => (el.matches('select') ? [...el.options].find((one) => one.defaultSelected) ?? el.options[0] : { value: el.defaultValue }).value;
  const lineOf = (form) => form?.querySelector('[data-fh-reading]');
  let filling = false;
  let asked = null;
  let begun = false;

  function put(form, values) {
    filling = true;
    for (const [name, value] of Object.entries(values)) {
      const el = form.elements[name];
      if (!el || el.value === value || (el.matches('select') && ![...el.options].some((one) => one.value === value))) continue;
      el.value = value;
      el.dispatchEvent(new Event('input', { bubbles: true }));
      if (el.matches('select')) el.dispatchEvent(new Event('change', { bubbles: true }));
    }
    filling = false;
  }

  // One mark, the same everywhere: the violet edge and the words, for a field that says what was read.
  function mark(form) {
    const reading = JSON.parse(lineOf(form)?.dataset.fhReading ?? '{}');
    const filled = record(form);
    for (const name of FIELDS) {
      const el = form.elements[name];
      if (!el) continue;
      const on = Boolean(reading.says && filled?.id === reading.id && !filled.out && filled.after[name] && el.value === filled.after[name]
        && !(el.matches('select') && el.value === blankOf(el)));
      const field = el.closest('.fh-field');
      field.classList.toggle('fh-ai', on);
      const says = field.querySelector('.fh-ai__says');
      if (!on) says?.remove();
      else if (!says) el.labels[0].append(' ', element('span', { className: 'fh-ai__says', textContent: reading.says }));
    }
  }

  // What the form becomes with what was read. A name she gave stays, and what she wrote about how it is made, above what
  // was read; a number of people nobody chose goes where the page says none.
  function merged(form, reading, filled) {
    const has = valuesOf(form);
    const { fields } = reading;
    // (The name in an address is only a guess.)
    const guess = (el) => el.dataset.fhGuessed !== undefined && el.value === el.defaultValue;
    const mine = (name) => has[name] && has[name] !== filled?.after[name] && !guess(form.elements[name]);
    const out = {};
    for (const name of FIELDS) if (fields[name] !== undefined && name in has) out[name] = String(fields[name]);
    if (mine('name')) delete out.name;
    if (out.how && mine('how') && !has.how.includes(out.how)) out.how = `${has.how}\n\n${out.how}`;
    if (form.dataset.fhPartial !== undefined) {
      for (const name of ['servings', 'prep_minutes', 'cook_minutes', 'link', 'meal']) if (mine(name)) delete out[name];
    } else if (!out.servings && !reading.suggested && has.servings === form.elements.guess?.value) out.servings = '';
    return out;
  }

  function fill(form, reading) {
    const old = record(form);
    const before = old?.id && old.id !== reading.id && Object.entries(old.after).every(([name, value]) => form.elements[name]?.value === value) ? old.before : valuesOf(form);
    const after = merged(form, reading, old);
    put(form, after);
    record(form, { id: reading.id, before, after, now: valuesOf(form) });
  }

  // The line above the form as it is now: filled in, taken out again, or not put in at all because something else was
  // begun here.
  function drawLine(form) {
    const line = lineOf(form);
    if (!line) return;
    const reading = JSON.parse(line.dataset.fhReading);
    const filled = record(form);
    const button = line.querySelector('[data-fh-read-back]');
    const mine = filled?.id === reading.id;
    line.querySelector('[name=read]').disabled = !mine || Boolean(filled.out);
    const had = mine && Object.entries(filled.before).some(([name, value]) => value && value !== blankOf(form.elements[name]));
    button.textContent = !mine ? 'Put in what was read' : filled.out ? 'Put it in again' : had ? 'Put back what I had' : 'Take it out again';
    button.parentElement.hidden = false;
    line.querySelector('.fh-read__other')?.remove();
    const words = line.querySelector('p');
    words.hidden = !mine;
    if (!mine) line.prepend(element('p', { className: 'fh-read__other', textContent: 'You had begun something else here, so what was read is not filled in yet.' }));
    mark(form);
  }

  // What was read: the photos stand large above the ingredients, and a PDF by its name with a way to open it. They are the
  // photos of the form's own field, which are saved with the recipe; a PDF is uploaded when she saves.
  let papers = [];
  let compare = false;
  let seen = [];
  const photosOf = (form) => form.querySelector('[data-fh-photos]');
  function drawSeen(form) {
    const place = form.querySelector('[data-fh-seen]');
    if (!place) return;
    seen.forEach((url) => URL.revokeObjectURL(url));
    seen = [];
    const at = (file) => {
      seen.push(URL.createObjectURL(file));
      return seen.at(-1);
    };
    const pictures = compare ? [...photosOf(form).files] : [];
    place.replaceChildren(...pictures.map((file, i) => {
      const image = element('img', { alt: `The photo that was read${pictures.length > 1 ? `, ${i + 1} of ${pictures.length}` : ''}`, src: at(file) });
      // HEIC, in most browsers: then the name says which it is.
      image.onerror = () => image.replaceWith(element('p', { textContent: file.name }));
      return image;
    }), ...papers.map((file) => {
      const off = element('button', { type: 'button', className: 'fh-btn', textContent: '×' });
      off.setAttribute('aria-label', `Remove ${file.name}`);
      off.addEventListener('click', () => {
        papers = papers.filter((one) => one !== file);
        keep(form);
        drawSeen(form);
        (place.querySelector('button') ?? lineOf(form) ?? photosOf(form)).focus();
      });
      return element('div', { className: 'fh-seen__paper' }, element('a', { href: at(file), target: '_blank', rel: 'noopener', textContent: file.name }), off);
    }));
    place.hidden = !place.children.length;
  }
  // On the shelf of this device, under the key of the reading, for a week.
  function keep(form) {
    const { key } = JSON.parse(lineOf(form)?.dataset.fhReading ?? '{}');
    const files = [...photosOf(form).files, ...papers];
    if (key && files.length) hub.keepFiles(`reading-${key}`, files);
    if (key) record(form, { ...record(form), bare: !files.length });
  }
  async function bringFiles(form, reading) {
    if (!reading.key || photosOf(form).files.length || papers.length || record(form)?.bare) return;
    const files = await hub.keptFiles(`reading-${reading.key}`);
    if (!form.isConnected || photosOf(form).files.length) return;
    papers = files.filter((file) => !isPicture(file));
    if (files.length) hub.setPhotos(photosOf(form), files.filter(isPicture));
    // The words of the draft say that photos are missing, which they are not.
    const told = form.querySelector('.fh-draft p');
    if (told && files.length) told.textContent = told.textContent.replace(/ Add the photos? again\.$/, '');
    if (!files.length && !lineOf(form).querySelector('.fh-read__gone')) {
      lineOf(form).querySelector('p').after(element('p', { className: 'fh-read__gone', textContent: `The ${reading.files === 1 ? 'photo is' : 'photos are'} not on this device. Add ${reading.files === 1 ? 'it' : 'them'} again to keep ${reading.files === 1 ? 'it' : 'them'} with the recipe.` }));
    }
    drawSeen(form);
  }

  // The form as the reading in the address has it, after every time the page was drawn.
  function showRead() {
    for (const form of root.querySelectorAll('form[data-fh-draft]')) {
      // A PDF goes up before the rest, and only its number goes with the form.
      form.sync = () => sendPapers(form);
      const line = lineOf(form);
      if (line) showLine(form, line);
      else if (record(form)) settle(form);
      drawSeen(form);
      showMore(form);
    }
  }
  function showLine(form, line) {
    const reading = JSON.parse(line.dataset.fhReading);
    const filled = record(form);
    const mine = asked === reading.id;
    if (mine || (filled?.id !== reading.id && !form.dataset.dirty)) {
      form.closest('details').open = true;
      fill(form, reading);
    } else if (filled?.id === reading.id && !filled.out) put(form, { meal: filled.now.meal ?? '' });
    const inIt = record(form)?.id === reading.id;
    compare = compare || (inIt && Boolean(reading.key));
    // The steps are in there, and there would be nothing to compare with otherwise.
    for (const fold of form.querySelectorAll('details')) fold.open ||= Boolean(reading.key) || [...fold.querySelectorAll('textarea, input[type=text]')].some((el) => el.value);
    drawLine(form);
    if (inIt) bringFiles(form, reading);
    // What was begun waits behind its button, which says what it is.
    const around = form.closest('details');
    if (!around.open && form.dataset.fhPartial === undefined) {
      const button = around.querySelector('summary');
      const name = form.elements.name.value.trim();
      button.dataset.fhLabel ??= button.textContent;
      button.textContent = `Unfinished recipe${name && `: ${name}`}`;
    }
    if (begun) form.querySelector('.fh-draft').hidden = false;
    begun = false;
    if (!mine) return;
    asked = null;
    line.focus({ preventScroll: true });
    line.scrollIntoView({ block: 'start' });
  }
  // Something was filled in, and the page has no line about it: it is saved by now, or its week is over. Or she went away
  // and came back, and the words of the draft are there, but not whose they are.
  function settle(form) {
    const { id } = record(form);
    if (new URL(location.href).searchParams.get('read') === id || !form.dataset.dirty) {
      record(form, null);
      papers = [];
      compare = false;
      return;
    }
    begun = true;
    inAddress('read', id);
    hub.refresh();
  }
  async function sendPapers(form) {
    const now = document.getElementById(form.id) ?? form;
    now.querySelectorAll('[name="file_ids[]"], [name="fresh_files[]"]').forEach((el) => el.remove());
    for (const file of papers) {
      hub.say(`Uploading ${file.name}…`, { stay: true });
      const id = await hub.upload(file, { category: null });
      for (const name of ['file_ids[]', ...(hub.uploaded.has(id) ? ['fresh_files[]'] : [])]) {
        const field = element('input', { type: 'hidden', name, value: String(id) });
        field.dataset.fhKeep = '';
        now.append(field);
      }
    }
  }

  // The answer is in the form it was asked for, or in the one for a new recipe, which may be on another page.
  async function show(id, formId) {
    asked = id;
    if (!document.getElementById(formId)) {
      location.assign(`${location.pathname}?recipes=1&read=${id}#week-recipe`);
      return;
    }
    inAddress('read', id);
    document.getElementById(formId).closest('details').open = true;
    root.querySelectorAll('.fh-from__link').forEach((one) => { one.open = false; });
    await hub.refresh();
  }

  // Beside the buttons: what the hub is doing, what came of it, and what can be done next. The page may be drawn again
  // meanwhile, so the place is known by its number.
  const places = () => [...root.querySelectorAll('[data-fh-from]')];
  const formAt = (at) => document.getElementById(places()[at]?.dataset.fhFrom);
  let told = null;
  function tell(at, message, ways = []) {
    told = message ? { at, message, ways } : null;
    drawTold();
  }
  function drawTold({ again = false } = {}) {
    places().forEach((from, i) => {
      const [status, ways] = from.querySelector('.fh-from__says').children;
      const mine = told?.at === i ? told : null;
      // Said once, and not every time the page is drawn.
      if (again) status.removeAttribute('role');
      else status.setAttribute('role', 'status');
      if (status.textContent !== (mine?.message ?? '')) status.textContent = mine?.message ?? '';
      ways.replaceChildren(...mine?.ways ?? []);
      ways.hidden = !ways.children.length;
    });
  }
  const way = (label, onclick) => element('button', { type: 'button', className: 'fh-btn', textContent: label, onclick });

  // One thing at a time. `work` returns the answer of a task or of the endpoint, or null when she closed the window. What was
  // found is for the form of a recipe, or for `then`; `none` says that there was nothing.
  let reading = false;
  async function read(at, work, { doing = '', again = null, then = null, none = unread } = {}) {
    if (reading) return;
    reading = true;
    const formId = places()[at].dataset.fhFrom;
    tell(at, doing);
    try {
      const answer = await work();
      if (!answer) tell(at, again ? 'Not read yet.' : '', again ? [way('Read it with AI', again)] : []);
      else if (!answer.found) await none(at, answer);
      else {
        tell(at, '');
        // The message about the one before would lie over this one.
        document.getElementById('fh-toast').hidden = true;
        await (then ? then(answer.id) : show(answer.id, formId));
      }
    } catch (error) {
      tell(at, error.message);
    } finally {
      reading = false;
    }
  }
  // A page the hub cannot read: she copies the ingredients herself, as ever. The link stays with the recipe.
  const openPage = (link) => element('a', { className: 'fh-btn', href: link, target: '_blank', rel: 'noopener noreferrer', textContent: 'Open the page' });
  function unread(at, { message, link, ai }) {
    const form = formAt(at);
    if (link && form && !form.elements.link.value) put(form, { link });
    tell(at, message, [
      ...ai ? [way('Read it with AI', () => read(at, () => ask('recipe', { params: { link } })))] : [],
      ...link ? [openPage(link)] : [],
    ]);
    if (link && form && !ai) form.elements.ingredients.focus();
  }

  const newKey = () => [...crypto.getRandomValues(new Uint8Array(12))].map((n) => n.toString(16).padStart(2, '0')).join('');
  // The photos go into the form's own field at once, so they are kept with the recipe even when nothing is read.
  function readFiles(at, files, key = newKey()) {
    const form = formAt(at);
    const field = photosOf(form);
    compare = true;
    papers = files.filter((file) => !isPicture(file));
    const there = [...field.files];
    hub.setPhotos(field, [...there, ...files.filter((file) => isPicture(file) && !there.some((one) => one.name === file.name && one.size === file.size))]);
    // As if she had chosen them there: the page keeps what is in a form she has begun.
    for (const kind of ['input', 'change']) field.dispatchEvent(new Event(kind, { bubbles: true }));
    drawSeen(form);
    hub.keepFiles(`reading-${key}`, files);
    return read(at, () => ask('recipe', { files, params: { key } }), { again: () => readFiles(at, files, key) });
  }
  async function readWhat(at, { key, link, which, resources, ai }) {
    if (link && !ai) {
      await read(at, () => post('recipe-page', { link, which }), { doing: 'Reading the page…' });
      return;
    }
    const files = key ? await hub.keptFiles(`reading-${key}`) : undefined;
    if (files && !files.length) {
      tell(at, 'The photo is not on this device any more. Choose it again.');
      return;
    }
    const params = { ...which && { which }, ...link && { link }, ...files && { key: newKey() } };
    if (files) await hub.keepFiles(`reading-${params.key}`, files);
    await read(at, () => ask('recipe', { ...files && { files }, ...resources && { resources }, params }));
  }

  root.addEventListener('click', ({ target }) => {
    const at = places().indexOf(target.closest('[data-fh-from]'));
    const button = target.closest('button');
    if (!button) return;
    if (at >= 0 && button.dataset.fhRead) readWhat(at, JSON.parse(button.dataset.fhRead));
    if (at >= 0 && button.dataset.fhReadFiles !== undefined) button.nextElementSibling.click();
    const { form } = button;
    if (button.dataset.fhReadBack !== undefined) {
      const line = lineOf(form);
      const now = JSON.parse(line.dataset.fhReading);
      const filled = record(form);
      if (filled?.id !== now.id) {
        fill(form, now);
        compare = compare || Boolean(now.key);
        bringFiles(form, now);
      } else {
        const here = valuesOf(form);
        put(form, filled.out ? filled.now : filled.before);
        record(form, filled.out ? { ...filled, before: here, out: false } : { ...filled, now: here, out: true });
      }
      drawLine(form);
      showMore(form);
      // Its words have changed under her finger, and they say what the next tap does.
      button.focus();
    }
    const above = () => places().findIndex((from) => from.dataset.fhFrom === form.id);
    if (button.dataset.fhReadName !== undefined) read(above(), () => ask('recipe', { params: { name: form.elements.name.value.trim(), eat: form.elements.servings.value.trim() } }));
    if (button.dataset.fhReadText !== undefined) read(above(), () => ask('recipe', { params: { text: form.elements.ingredients.value } }));
    // Discarded: the page is as ever, also after a reload.
    if (button.dataset.fhDiscard !== undefined && lineOf(form)) forget(form);
  });
  function forget(form) {
    record(form, null);
    papers = [];
    compare = false;
    inAddress('read', null);
    lineOf(form)?.remove();
    drawSeen(form);
    root.querySelectorAll('.fh-ai').forEach((el) => el.classList.remove('fh-ai'));
    root.querySelectorAll('.fh-ai__says').forEach((el) => el.remove());
  }
  root.addEventListener('submit', (event) => {
    if (event.target.dataset.fhReadLink === undefined) return;
    event.preventDefault();
    const field = event.target.elements.address;
    if (!field.value.trim()) {
      field.focus();
      return;
    }
    readWhat(places().indexOf(event.target.closest('[data-fh-from]')), { link: field.value.trim() });
  });
  root.addEventListener('change', ({ target }) => {
    const at = places().indexOf(target.closest('[data-fh-from]'));
    if (at >= 0 && target.type === 'file') {
      const files = [...target.files];
      target.value = '';
      if (files.length > 4) tell(at, 'Four files at most go out at once. Choose the pages of one recipe.');
      else if (files.length) readFiles(at, files);
      return;
    }
    // Taken out with its ×, or one more was added.
    if (target.matches('[data-fh-photos]') && target.form?.matches('[data-fh-draft]')) {
      if (lineOf(target.form)) keep(target.form);
      drawSeen(target.form);
    }
  });
  for (const kind of ['input', 'change']) {
    root.addEventListener(kind, ({ target }) => {
      const { form } = target;
      if (filling || !form?.matches('form[data-fh-draft]')) return;
      const filled = lineOf(form) && record(form);
      if (filled) {
        if (!filled.out) record(form, { ...filled, now: valuesOf(form) });
        mark(form);
      }
      showMore(form);
    });
  }

  // Below the ingredients: a recipe for a name alone, and one in words the hub cannot take apart itself.
  const usable = new Map();
  let resting;
  function showMore(form) {
    const box = form.querySelector('[data-fh-read-more]');
    if (!box) return;
    const { name, ingredients } = form.elements;
    const text = ingredients.value.trim();
    // Short lines are a list. Of longer ones the server knows whether it can use them.
    const doubt = text.split('\n').some((line) => line.length > 60);
    if (doubt && !usable.has(text)) {
      clearTimeout(resting);
      resting = setTimeout(async () => {
        const answer = await post('recipe-page', { text }).catch(() => null);
        if (!answer) return;
        usable.set(text, answer.found);
        showMore(document.getElementById(form.id) ?? form);
      }, 400);
    }
    const offered = { 'data-fh-read-name': name.value.trim() && !text, 'data-fh-read-text': doubt && usable.get(text) === false };
    for (const [which, on] of Object.entries(offered)) {
      const button = box.querySelector(`[${which}]`);
      if (!button) continue;
      button.hidden = !on;
      const why = button.previousElementSibling;
      if (why?.matches('p')) why.hidden = !on;
    }
    box.hidden = !Object.values(offered).some(Boolean);
  }

  // What several recipes need (src/65-from-recipes.lua). Her ticks for the recipes stand in the address, and so do the
  // readings with ingredients for some of them. What she has unticked waits on this device while she is away on the page of
  // a recipe.
  const needs = () => document.getElementById('recipe-needs-form');
  const unticked = () => `family-hub-needs:${needs().elements.needs.value}`;
  let there = false;
  async function showFound(id) {
    const got = new URL(location.href).searchParams.get('got');
    inAddress('got', [got, id].filter(Boolean).join('.'));
    await hub.refresh();
    goTo('recipe-needs-found');
  }
  function goTo(id) {
    const el = document.getElementById(id);
    el?.focus({ preventScroll: true });
    el?.scrollIntoView({ block: 'center' });
  }
  function showNeeds() {
    const form = needs();
    if (form && !there) {
      for (const [id, on] of Object.entries(JSON.parse(sessionStorage.getItem(unticked()) ?? '{}'))) {
        const box = document.getElementById(id);
        if (!box || box.checked === on) continue;
        box.checked = on;
        form.dataset.dirty = '1';
      }
    }
    // They are on the list: on to that.
    if (there && !form) {
      document.getElementById('to-buy-h')?.setAttribute('tabindex', '-1');
      goTo('to-buy-h');
    }
    there = Boolean(form);
    root.querySelectorAll('[data-fh-count]').forEach(({ form: one }) => count(one));
  }
  // A button that says how many are ticked above it.
  function count(form) {
    for (const button of form.querySelectorAll('[data-fh-count]')) {
      const { name, none, one, many } = JSON.parse(button.dataset.fhCount);
      const n = form.querySelectorAll(`[name="${name}"]:checked`).length;
      button.textContent = [none, one][n] ?? many.replace('#', n);
    }
  }
  root.addEventListener('change', ({ target }) => {
    const { form } = target;
    if (!form) return;
    count(form);
    if (form !== needs()) return;
    if (target.name === 'keys[]') {
      const other = [...form.querySelectorAll('[name="keys[]"]')].filter((box) => box.checked !== box.defaultChecked);
      sessionStorage.setItem(unticked(), JSON.stringify(Object.fromEntries(other.map((box) => [box.id, box.checked]))));
    }
    // Whether the plan has what was found, or the list alone, changes what is missing.
    if (target.name === 'write[]') {
      const flipped = new Set((new URL(location.href).searchParams.get('flip') ?? '').split('.').filter(Boolean));
      if (!flipped.delete(target.value)) flipped.add(target.value);
      inAddress('flip', [...flipped].join('.'));
      hub.refresh();
    }
  });
  root.addEventListener('click', ({ target }) => {
    const button = target.closest('[data-fh-need-read], [data-fh-need-link]');
    if (!button) return;
    const at = places().indexOf(button.closest('[data-fh-from]'));
    // The page names those of which nothing could be read.
    const none = async (place, { id, message, link }) => {
      if (id) await showFound(id);
      tell(place, message ?? 'Nothing could be read this time.', link ? [openPage(link)] : []);
    };
    if (button.dataset.fhNeedLink) read(at, () => post('recipe-page', JSON.parse(button.dataset.fhNeedLink)), { doing: 'Reading the page…', then: showFound, none });
    else {
      const { recipes, eat, resources } = JSON.parse(button.dataset.fhNeedRead);
      read(at, () => ask('ingredients', { params: { recipes, eat }, ...resources.length && { resources } }), { then: showFound, none });
    }
  });

  // Ideas for the empty days (src/66-ideas.lua). What she ticks is kept with them, so that it is there after a reload.
  function askIdeas(el, params) {
    const { reading: id, days } = params;
    read(places().indexOf(el.closest('[data-fh-from]')), () => ask('dinners', { params }), {
      then: async (idea) => {
        inAddress('ideas', idea);
        const panel = document.getElementById('plan-ask');
        if (panel) panel.open = false;
        await hub.refresh();
        // Another one for a day: there; and to all of them otherwise.
        goTo(id ? `idea-${days[0]}` : 'plan-ideas-found');
      },
      none: (at) => tell(at, 'No idea came back. Ask once more.'),
    });
  }
  root.addEventListener('submit', (event) => {
    const form = event.target;
    if (form.dataset.fhAskIdeas === undefined) return;
    event.preventDefault();
    const days = new FormData(form).getAll('days[]');
    if (days.length) askIdeas(form, { days, wish: form.elements.wish.value.trim() });
    else tell(places().indexOf(form.closest('[data-fh-from]')), 'Tick a day first.');
  });
  root.addEventListener('click', ({ target }) => {
    const button = target.closest('[data-fh-ideas-ask]');
    if (button) askIdeas(button, JSON.parse(button.dataset.fhIdeasAsk));
  });
  root.addEventListener('change', ({ target }) => {
    if (target.form?.id !== 'plan-ideas-form') return;
    const { id } = JSON.parse(target.form.dataset.fhArgs);
    const on = target.checked;
    // Kept there, it is nothing a redraw has to put back: by then another dish may stand on that day.
    // Not kept is not lost: it is still ticked on the page.
    post('reading', { op: 'change', id, changes: [{ n: Number(target.value), on }] }).then(() => { target.defaultChecked = on; }, () => {});
  });

  // The address she is to write down may stand in the form already.
  root.addEventListener('toggle', ({ target }) => {
    if (!target.matches('.fh-from__link') || !target.open) return;
    const { address } = target.querySelector('form').elements;
    const at = places().indexOf(target.closest('[data-fh-from]'));
    address.value ||= formAt(at)?.elements.link.value ?? '';
    if (document.activeElement === target.querySelector('summary')) address.focus();
  }, true);

  document.addEventListener('fh:refreshed', () => {
    showRead();
    showNeeds();
    drawTold({ again: true });
  });
  showRead();
  showNeeds();
})();
