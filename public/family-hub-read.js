// The browser half of reading with AI: letters, cards and receipts, and recipes, shopping and
// dinners from them. It is loaded after family-hub.js, by pages that show one of these buttons or
// something that was read (env.reads in src/35-ui.lua). What goes to an AI, and when, is the
// host's window; this file starts it with mahAgent.run and shows what came back.
(() => {
  const hub = window.FamilyHub;
  if (!hub) return;
  const script = document.querySelector('script[data-api]');

  // One of the hub's own endpoints, such as 'reading'. Throws a sentence for her when it did not work;
  // `lost` when there was no answer, and `answer` what came with a refusal.
  async function post(name, what) {
    const body = JSON.stringify(what);
    const response = await fetch(`${script.dataset.api}/${name}`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': document.querySelector('meta[name="csrf-token"]')?.content ?? '' },
      body,
      // Sent to the end although she leaves the page; browsers allow that for short ones.
      keepalive: body.length < 20000,
    }).catch(() => null);
    if (!response || [502, 503, 504].includes(response.status)) throw Object.assign(new Error('The connection was lost. Try again.'), { lost: true });
    const answer = await response.json().catch(() => null);
    if (!response.ok || !answer) throw Object.assign(new Error(answer?.error || 'The server did not accept that. Reload the page and try again.'), { answer, status: response.status });
    return answer;
  }

  // ---- Letters, cards and receipts: the way in and the check page --------------
  {
    const root = document.querySelector('.fh-hub');
    const user = script.dataset.user ?? 0;
    const MOST = 6;
    const byId = (id) => document.getElementById(id);
    const isPdf = (file) => file.type === 'application/pdf' || /\.pdf$/i.test(file.name);

    // What is said to who cannot see it: once, and only what is news. It stands outside of the part
    // that is drawn again, or it would be read out each time.
    const voice = document.createElement('p');
    voice.className = 'fh-sr-only';
    voice.setAttribute('role', 'status');
    root.append(voice);
    let speaking = 0;
    function tell(words) {
      voice.textContent = '';
      clearTimeout(speaking);
      speaking = setTimeout(() => { voice.textContent = words; }, 60);
    }

    // The host's window, with what would go out. Answers its result, or null when nothing came back.
    async function ask(request) {
      if (!window.mahAgent) {
        hub.say('Reading with AI is not ready yet. Try again in a moment.', { bad: true });
        return null;
      }
      try {
        return await window.mahAgent.run('family-hub:read', request);
      } catch (error) {
        console.error(error);
        hub.say('The window for the AI could not be opened. Close other windows on this page and try again.', { bad: true });
        return null;
      }
    }
    const leaveFor = (answer) => location.assign(answer.result.redirect);

    // The photos wait on the device under this key before anything goes out: a tab that dies after the
    // answer still finds them. A pasted text lies beside them.
    const newKey = () => `reading-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
    async function putAside(files, text) {
      const key = newKey();
      if (files.length) await hub.keepFiles(key, files);
      if (text) await hub.keepFiles(`${key}-text`, [new File([text], 'text.txt', { type: 'text/plain' })]);
      return key;
    }
    const tooMany = (files) => files.length > MOST && `${MOST} files at most can be read at once. Take ${files.length - MOST === 1 ? 'one' : files.length - MOST} out.`;
    // A long PDF that ended without an answer is not to cost the same for the same again.
    const isLong = (files) => files.length > 1 || files.some(isPdf);

    // ---- The capture box ----
    const box = byId('fh-capture-ai');
    if (box) {
      const line = byId('fh-capture-text');
      const photos = byId('fh-capture-photos');
      const button = byId('fh-capture-read');
      let pasted = '';
      let first = null;
      const showWay = () => {
        // It was about what was chosen before.
        first?.remove();
        first = null;
        box.toggleAttribute('data-pasted', Boolean(pasted));
        const some = photos.files.length;
        button.textContent = some && 'images' in box.dataset ? `Read what is on ${some === 1 ? 'it' : 'them'} with AI` : 'Read this text with AI';
      };
      // From the paste itself: the field cuts a letter off at 1,000 characters.
      line.addEventListener('paste', (event) => {
        const text = (event.clipboardData?.getData('text') ?? '').trim();
        if (text.length <= 300 && text.split('\n').length < 5) return;
        pasted = text;
        showWay();
      }, true);
      line.addEventListener('input', () => {
        if (line.value.trim()) return;
        pasted = '';
        showWay();
      });
      photos.addEventListener('change', showWay);
      byId('fh-capture').addEventListener('reset', () => { pasted = ''; setTimeout(showWay); });
      // Photos of a line that was begun before come back later than this script.
      new MutationObserver(showWay).observe(byId('fh-capture-photos-chosen'), { childList: true });
      async function readBox(part = false) {
        const files = 'images' in box.dataset ? [...photos.files] : [];
        const many = tooMany(files);
        if (many) {
          hub.say(many, { bad: true });
          return;
        }
        const text = pasted;
        const note = text ? '' : line.value.trim();
        const key = await putAside(files, text);
        const answer = await ask({ params: { key, note, text, ...(part && { first: '1' }) }, files });
        if (answer?.status === 'done') {
          // They are on the check page from here on, and nothing is saved twice.
          hub.clearCapture();
          leaveFor(answer);
        } else if (answer && isLong(files) && !first) {
          first = button.cloneNode();
          first.id = 'fh-capture-read-first';
          first.textContent = 'Read only the first part with AI';
          first.addEventListener('click', () => readBox(true));
          button.after(' ', first);
        }
      }
      button.addEventListener('click', () => readBox());
      showWay();
    }

    // ---- The read page: what is to be read ----
    const start = byId('read-form');
    if (start) {
      const picker = byId('read-files');
      const wrong = byId('read-form-says');
      const text = byId('read-text');
      const note = byId('read-note');
      const START = 'reading-start';
      const DRAFT = `family-hub-read:${user}`;
      const complain = (words, field) => {
        wrong.hidden = !words;
        wrong.textContent = words || '';
        if (words) field?.focus();
      };
      // What she has chosen and written is there again when the phone rang meanwhile.
      const remember = () => {
        try { localStorage.setItem(DRAFT, JSON.stringify({ text: text.value, note: note.value, at: Date.now() })); } catch { /* a browser that keeps nothing */ }
      };
      const forget = () => {
        try { localStorage.removeItem(DRAFT); } catch { /* a browser that keeps nothing */ }
        return hub.keepFiles(START, []);
      };
      start.addEventListener('input', () => { complain(''); remember(); });
      picker?.addEventListener('change', () => {
        // A phone offers its videos here too.
        const files = [...picker.files].filter((file) => file.type.startsWith('image/') || /\.hei[cf]$/i.test(file.name) || isPdf(file));
        const others = picker.files.length - files.length;
        if (others) hub.setPhotos(picker, files);
        hub.keepFiles(START, files);
        complain(tooMany(files) || (others ? 'Only photos and PDFs can be read. The others were left out.' : ''));
      });
      (async () => {
        try {
          const left = JSON.parse(localStorage.getItem(DRAFT));
          if (left && Date.now() - left.at < 7 * 864e5) {
            text.value ||= left.text;
            note.value ||= left.note;
          }
        } catch { /* nothing was kept */ }
        const files = picker ? await hub.keptFiles(START) : [];
        if (files.length && !picker.files.length) hub.setPhotos(picker, files);
      })();
      async function readThese(part = false) {
        const files = picker ? [...picker.files] : [];
        const words = text.value.trim();
        if (!files.length && !words) {
          complain(picker ? 'Choose a photo or a PDF first, or paste the text.' : 'Paste the text first.', picker ?? text);
          return;
        }
        if (tooMany(files)) {
          complain(tooMany(files), picker);
          return;
        }
        const key = await putAside(files, words);
        const answer = await ask({ params: { key, note: note.value.trim(), text: words, ...(part && { first: '1' }) }, files });
        if (answer?.status === 'done') {
          await forget();
          leaveFor(answer);
        } else if (answer && isLong(files)) byId('read-first').hidden = false;
      }
      start.addEventListener('submit', (event) => { event.preventDefault(); readThese(); });
      byId('read-first').addEventListener('click', () => readThese(true));
    }

    // ---- A file of the library, from the inbox or "To file" ----
    root.addEventListener('click', async (event) => {
      const button = event.target.closest('[data-read-library]');
      if (!button) return;
      const answer = await ask({ params: {}, resources: [Number(button.dataset.readLibrary)] });
      if (answer?.status === 'done') leaveFor(answer);
    });

    // ---- The check page ----
    const page = () => {
      const at = byId('read');
      return at?.dataset.readId ? at : null;
    };
    if (page()) checkPage();

    function checkPage() {
      const id = page().dataset.readId;
      const state = () => page()?.dataset.state;
      const known = () => JSON.parse(page().dataset.files);

      // ---- The photos ----
      // Those of the device lie in the order they were sent in. One that is not here is an empty file.
      const none = () => new File([], '');
      const device = () => page().dataset.device || `reading-of-${id}`;
      let here = [];
      const at = (n) => known().slice(0, n).filter((file) => !file.resource).length - 1;
      const own = (n) => (here[at(n)]?.size ? here[at(n)] : null);
      const copies = new Map();
      const urls = new Map();
      function urlOf(file) {
        if (!urls.has(file)) urls.set(file, URL.createObjectURL(file));
        return urls.get(file);
      }
      const fileFor = (n) => own(n) ?? copies.get(n) ?? null;

      async function fetchCopy(n) {
        const answer = await post('reading', { op: 'photo', id, n }).catch(() => null);
        if (!answer) return;
        const bytes = Uint8Array.from(atob(answer.jpeg), (c) => c.charCodeAt(0));
        copies.set(n, new File([bytes], `${known()[n - 1].name.replace(/\.\w+$/, '') || `Photo ${n}`}.jpg`, { type: 'image/jpeg' }));
      }

      function putPicture(button, file, n) {
        if (button.dataset.shows === file.name + file.size) return;
        button.dataset.shows = file.name + file.size;
        if (isPdf(file)) {
          button.textContent = 'Open the PDF';
          button.hidden = false;
          return;
        }
        const image = new Image();
        image.alt = '';
        image.decoding = 'async';
        // HEIC, in most browsers: then its name says which it is.
        image.onerror = () => {
          image.remove();
          button.textContent = file.name || `Photo ${n}`;
          button.disabled = true;
        };
        image.src = urlOf(file);
        button.disabled = false;
        button.replaceChildren(image);
        button.hidden = false;
      }

      // Puts what is on this device into the places the page has for it, and says what is not.
      function showPictures() {
        if (!page()) return;
        for (const { n, kind, resource, copy } of known()) {
          if (resource || kind === 'text') continue;
          const file = fileFor(n);
          const place = byId(`read-file-${n}`);
          if (place) {
            const says = place.querySelector('[data-read-says]');
            if (file) putPicture(place.querySelector('[data-read-large]'), file, n);
            place.querySelector('[data-read-missing]').hidden = Boolean(own(n)) || state() !== 'open' && state() !== 'saved';
            says.textContent = own(n) ? ''
              : file ? 'A smaller copy. The photo itself is on the device it was taken with.'
                : kind === 'pdf' ? 'It is on the device it was chosen on.' : copy ? 'It could not be fetched.' : 'It is on the device it was taken with.';
          }
          for (const button of page().querySelectorAll(`.fh-read-thumb[data-read-large="${n}"]`)) if (file) putPicture(button, file, n);
        }
        sayKept();
      }
      // Before Save, once for all of them: what can only be kept as its copy here, and what not at all.
      function sayKept() {
        const place = byId('read-keep');
        if (!place) return;
        const smaller = [];
        const lacks = [];
        for (const { n, name, resource, kind } of known()) {
          const keeps = place.querySelector(`[data-read-keeps="${n}"]`);
          if (!keeps || resource || own(n) || keeps.querySelector('select')?.value === 'none') continue;
          if (fileFor(n)) smaller.push(n);
          else lacks.push(`${kind === 'pdf' ? name : 'A photo'} is not on this device. ${'paper' in keeps.dataset ? 'Choose it again before you save.' : 'The rest is saved without it.'}`);
        }
        if (smaller.length) lacks.unshift(smaller.length === 1 ? 'The smaller copy of the photo is saved. To keep the photo itself, choose it again or save where it was taken.' : 'The smaller copies of the photos are saved. To keep the photos themselves, choose them again or save where they were taken.');
        let says = place.querySelector('[data-read-lacks]');
        if (!lacks.length) {
          says?.remove();
          return;
        }
        if (!says) {
          says = document.createElement('p');
          says.className = 'fh-read-note';
          says.dataset.readLacks = '';
          place.append(says);
        }
        says.textContent = lacks.join(' ');
      }

      // 1600 pixels are enough to compare with on another device, and small enough to be kept with the reading.
      async function makeCopy(file) {
        const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
        const by = Math.min(1, 1600 / Math.max(bitmap.width, bitmap.height));
        const canvas = document.createElement('canvas');
        canvas.width = Math.round(bitmap.width * by);
        canvas.height = Math.round(bitmap.height * by);
        const paint = canvas.getContext('2d');
        paint.fillStyle = '#fff';
        paint.fillRect(0, 0, canvas.width, canvas.height);
        paint.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
        bitmap.close();
        for (const quality of [0.82, 0.65, 0.5, 0.35]) {
          const blob = await new Promise((resolve) => { canvas.toBlob(resolve, 'image/jpeg', quality); });
          if (blob?.type !== 'image/jpeg' || blob.size >= 700 * 1024) continue;
          const url = await new Promise((resolve) => {
            const reader = new FileReader();
            reader.onload = () => resolve(reader.result);
            reader.readAsDataURL(blob);
          });
          return url.slice(url.indexOf(',') + 1);
        }
        return null;
      }
      async function sendCopies() {
        for (const { n, kind, resource, copy } of known()) {
          if (kind !== 'image' || resource || copy || !own(n)) continue;
          // A photo no browser can draw has none.
          const jpeg = await makeCopy(own(n)).catch(() => null);
          if (jpeg) await post('reading', { op: 'keep_photo', id, n, jpeg }).catch(() => null);
        }
      }
      async function findPictures() {
        here = await hub.keptFiles(device());
        // The week of the reading begins again with each change, and theirs with it.
        if (here.length) hub.keepFiles(device(), here);
        showPictures();
        for (const { n, kind, resource, copy } of known()) if (kind === 'image' && !resource && copy && !own(n)) await fetchCopy(n);
        showPictures();
        if (state() === 'open') sendCopies();
      }
      async function takeHere(n, file) {
        const i = at(n);
        while (here.length <= i) here.push(none());
        here[i] = file;
        const kept = await hub.keepFiles(device(), here);
        showPictures();
        return kept;
      }

      // ---- One picture, large ----
      const large = document.createElement('dialog');
      large.className = 'fh-read-large';
      large.setAttribute('aria-labelledby', 'read-large-name');
      large.innerHTML = '<div class="fh-read-large__bar"><p id="read-large-name"></p><span class="fh-actions"><button type="button" class="fh-btn" aria-pressed="false">Closer</button><button type="button" class="fh-btn">Close</button></span></div><div class="fh-read-large__in" tabindex="0" role="group" aria-label="The picture"></div>';
      root.append(large);
      const [nearer, closes] = large.querySelectorAll('button');
      const inside = large.querySelector('.fh-read-large__in');
      const goNear = (on) => {
        inside.classList.toggle('fh-read-large__near', on);
        nearer.setAttribute('aria-pressed', String(on));
      };
      nearer.addEventListener('click', () => goNear(!inside.classList.contains('fh-read-large__near')));
      closes.addEventListener('click', () => large.close());
      inside.addEventListener('click', (event) => {
        if (!event.target.matches('img')) return;
        const near = !inside.classList.contains('fh-read-large__near');
        const [x, y] = [event.offsetX / event.target.width, event.offsetY / event.target.height];
        goNear(near);
        // To where she has tapped.
        if (near) inside.scrollTo(x * inside.scrollWidth - inside.clientWidth / 2, y * inside.scrollHeight - inside.clientHeight / 2);
      });
      function openLarge(n) {
        const { resource, name } = known()[n - 1];
        const file = fileFor(n);
        if (file && isPdf(file)) {
          window.open(urlOf(file), '_blank', 'noopener');
          return;
        }
        const image = new Image();
        image.alt = 'What was read';
        image.src = resource ? `/v1/resource/view?id=${resource}` : urlOf(file);
        inside.replaceChildren(image);
        byId('read-large-name').textContent = name;
        goNear(false);
        large.showModal();
        closes.focus();
      }

      // ---- Her side of it ----
      // Every change goes into the reading at once. One that could not be sent is kept on the device, in
      // the order she made them, and Save waits for it.
      const WAITS = `family-hub-reading:${user}:${id}`;
      let waiting = [];
      try { waiting = JSON.parse(localStorage.getItem(WAITS)) ?? []; } catch { /* a browser that keeps nothing */ }
      let kept = true;
      function store() {
        try {
          if (waiting.length) localStorage.setItem(WAITS, JSON.stringify(waiting));
          else localStorage.removeItem(WAITS);
          kept = true;
        } catch { kept = false; }
      }
      let lost = false;
      function showLost() {
        const line = byId('read-lost');
        if (!line) return;
        line.hidden = !lost;
        line.textContent = lost ? `No connection. ${kept ? 'What you changed is kept on this device and sent' : 'Leave this page open: what you changed is sent'} when it is back.` : '';
      }
      function setLost(now) {
        if (lost !== now) tell(now ? 'No connection. What you changed is kept on this device.' : 'The connection is back. What you changed is saved.');
        lost = now;
        showLost();
      }
      let sending = Promise.resolve(true);
      async function sendAll() {
        while (waiting.length) {
          const some = waiting.slice(0, 50);
          let answer;
          try {
            answer = await post('reading', { op: 'change', id, changes: some });
          } catch (error) {
            if (error.lost || error.status >= 500) {
              setLost(true);
              return false;
            }
            waiting = waiting.slice(some.length);
            store();
            if (error.answer?.state || error.answer?.gone) {
              waiting = [];
              store();
              await hub.refresh().catch(() => {});
              focusTitle();
            } else hub.say(error.message, { bad: true });
            return false;
          }
          waiting = waiting.slice(some.length);
          store();
          for (const one of answer.refused ?? []) refuse(one);
        }
        setLost(false);
        return true;
      }
      function flush() {
        sending = sending.then(sendAll, sendAll);
        return sending;
      }
      async function change(one) {
        waiting.push(one);
        store();
        showLost();
        if (await flush()) await redraw();
      }
      const again = async () => { if (waiting.length && await flush()) await redraw(); };
      addEventListener('online', again);
      // Back from her calendar, or from Jonas's phone, where it may have gone on.
      document.addEventListener('visibilitychange', async () => {
        if (document.hidden || !page()) return;
        if (waiting.length) await again();
        else if (state() === 'open') redraw();
      });
      setInterval(() => { if (lost) again(); }, 10000);

      // ---- The fields ----
      const entryOf = (el) => Number(el.closest('[data-read-entry]')?.dataset.readEntry);
      const fieldOf = (el) => el.closest?.('[data-read-field]');
      const controls = (group) => [...group.querySelectorAll('input, select, textarea')];
      const wasOn = (el) => (el.matches('select') ? ([...el.options].find((o) => o.defaultSelected) ?? el.options[0])?.value : el.defaultValue);
      // What a field says, as the reading keeps it; `before` is what the server has drawn.
      function valueOf(group, before = false) {
        const all = controls(group);
        const ticked = (el) => (before ? el.defaultChecked : el.checked);
        const text = (el) => (before ? wasOn(el) : el.value).trim();
        switch (group.dataset.readType) {
          case 'boolean': return ticked(all[0]);
          case 'people': {
            const some = all.filter(ticked).map((el) => el.value);
            return some.includes('all') ? 'all' : some.map(Number);
          }
          case 'person': return all[0].type === 'radio' ? all.find(ticked)?.value ?? '' : text(all[0]);
          case 'days': return all.map(text).filter(Boolean);
          case 'lines': return text(all[0]).split('\n').map((line) => line.trim()).filter(Boolean);
          case 'number': return text(all[0]).replace(',', '.');
          default: return text(all[0]);
        }
      }
      function complainAt(group, words) {
        const wrong = group.querySelector('.fh-read-wrong');
        if (!wrong) return;
        wrong.hidden = !words;
        wrong.textContent = words;
        for (const el of controls(group)) {
          if (words) {
            el.setAttribute('aria-invalid', 'true');
            el.setAttribute('aria-describedby', wrong.id);
          } else {
            el.removeAttribute('aria-invalid');
            el.removeAttribute('aria-describedby');
          }
        }
      }
      const groupAt = (n, name) => byId(`read-${n}-f-${name}-wrong`)?.closest('[data-read-field]');
      function refuse({ n, field }) {
        const group = groupAt(n, field);
        if (!group) return;
        group.dataset.readRefused = '1';
        complainAt(group, 'The hub cannot use that. Put it right, or empty the field.');
        tell('That could not be used.');
      }
      const sent = new WeakMap();
      let chosen = null;
      function commit(el) {
        const group = fieldOf(el);
        const n = group && entryOf(group);
        if (!n) return;
        chosen = el;
        // Half a date is none: it would empty the field.
        if (controls(group).some((one) => one.validity.badInput)) {
          group.dataset.readRefused = '1';
          complainAt(group, 'That is not complete yet.');
          return;
        }
        const value = valueOf(group);
        const before = sent.has(group) ? sent.get(group) : valueOf(group, true);
        if (JSON.stringify(value) === JSON.stringify(before)) return;
        sent.set(group, value);
        delete group.dataset.readRefused;
        complainAt(group, '');
        // The mark is for what an AI has filled in, and this is hers now.
        group.classList.remove('fh-ai');
        group.querySelector('.fh-ai__says')?.remove();
        change({ n, fields: { [group.dataset.readField]: value } });
      }
      const picksDay = (el) => el.matches('input[type=date], input[type=time]');
      let settling = 0;
      root.addEventListener('change', (event) => {
        const el = event.target;
        if (!page()?.contains(el)) return;
        if (el.matches('[data-read-on]')) change({ n: entryOf(el), on: el.checked });
        else if (el.matches('[data-read-keep]')) change({ answers: { [`keep:${el.dataset.readKeep}`]: el.value } });
        else if (el.matches('[data-read-again]')) chooseAgain(el);
        else if (el.matches('[data-read-own]')) ownPhoto(el);
        else if (fieldOf(el)) {
          // "Everyone" and names do not go together.
          if (fieldOf(el).dataset.readType === 'people' && el.checked) {
            for (const one of controls(fieldOf(el))) if (one !== el && (el.value === 'all' || one.value === 'all')) one.checked = false;
          }
          // A date that is typed is a new one with every digit: it is taken when she stops.
          clearTimeout(settling);
          if (picksDay(el) && document.activeElement === el) settling = setTimeout(() => { if (el.isConnected) commit(el); }, 1200);
          else commit(el);
        }
      });
      root.addEventListener('focusout', ({ target }) => {
        if (!page()?.contains(target)) return;
        if (picksDay(target) && fieldOf(target)) {
          clearTimeout(settling);
          commit(target);
        }
        // What was left alone because she was in it is drawn now.
        if (behind) setTimeout(() => { if (behind) redraw(); });
      });
      addEventListener('pagehide', () => {
        const el = document.activeElement;
        if (el && page()?.contains(el) && fieldOf(el)) commit(el);
      });
      root.addEventListener('submit', (event) => {
        if (!page()?.contains(event.target)) return;
        const form = event.target;
        if (form.id === 'read-fix-form') tellAI(event);
        else if (form.id === 'read-again-form') readAgain(event);
        else if (form.closest('[data-read-entry]')) {
          event.preventDefault();
          if (fieldOf(document.activeElement ?? form)) commit(document.activeElement);
        }
      });

      // ---- Drawing again ----
      // Part by part, and never the field she is writing in: with a keyboard open, a field that is drawn
      // anew closes it.
      const partsOf = (tree) => [...tree.querySelectorAll('[data-part]')];
      const drawn = new Map(partsOf(document).map((one) => [one.id, one.outerHTML]));
      // (A list that is open would close as well, but for the one she has just chosen from.)
      const writes = (el) => el?.matches?.('textarea, input:not([type=checkbox], [type=radio], [type=file])') || (el?.matches?.('select') && el !== chosen);
      let turn = 0;
      let behind = false;
      let released = Promise.resolve();
      document.addEventListener('pointerdown', () => {
        released = new Promise((resolve) => {
          const up = () => setTimeout(resolve, 60);
          setTimeout(resolve, 3000);
          for (const name of ['pointerup', 'pointercancel']) addEventListener(name, up, { once: true, capture: true });
        });
      }, true);
      const questions = () => Number(page()?.querySelector('.fh-read__main')?.dataset.readQuestions ?? 0);
      const entries = () => [...page()?.querySelectorAll('[data-read-entry]') ?? []].map((one) => one.id).join();

      async function redraw() {
        const mine = ++turn;
        const response = await fetch(location.href, { headers: { Accept: 'text/html' } }).catch(() => null);
        if (!response?.ok) return;
        const next = new DOMParser().parseFromString(await response.text(), 'text/html');
        await released;
        if (mine !== turn || !page()) return;
        const before = questions();
        const nextPage = next.getElementById('read');
        const same = nextPage?.dataset.state === state() && [...nextPage.querySelectorAll('[data-read-entry]')].map((one) => one.id).join() === entries()
          && partsOf(nextPage).map((one) => one.id).join() === partsOf(page()).map((one) => one.id).join();
        if (!same) {
          // What is in the fields is in the reading as well, but for the one she is writing in.
          for (const form of page().querySelectorAll('[data-read-entry] form')) if (!form.contains(document.activeElement) || !writes(document.activeElement)) delete form.dataset.dirty;
          await hub.refresh().catch(() => {});
          return;
        }
        const active = document.activeElement;
        const top = active && page().contains(active) ? active.getBoundingClientRect().top : null;
        behind = false;
        for (const part of partsOf(nextPage)) {
          const old = byId(part.id);
          if (drawn.get(part.id) === part.outerHTML) continue;
          if (old.contains(active) && writes(active) && part.querySelector(`#${CSS.escape(active.id)}`) || old.querySelector('[data-read-refused]')) {
            behind ||= !old.querySelector('[data-read-refused]');
            continue;
          }
          drawn.set(part.id, part.outerHTML);
          for (const open of old.querySelectorAll('details[id]')) part.querySelector(`#${CSS.escape(open.id)}`)?.toggleAttribute('open', open.open);
          old.replaceWith(document.importNode(part, true));
        }
        for (const one of nextPage.querySelectorAll('[data-read-entry]')) byId(one.id).className = one.className;
        for (const name of ['files', 'conversation']) page().dataset[name] = nextPage.dataset[name];
        const main = page().querySelector('.fh-read__main');
        if (main) main.dataset.readQuestions = nextPage.querySelector('.fh-read__main').dataset.readQuestions;
        // Where she was: the same button, or, when its question is gone, the entry it stood on.
        if (active && !active.isConnected && active.id) {
          const back = byId(active.id) ?? byId(`${active.id.match(/^read-\d+/)?.[0]}-title`) ?? byId('read-title');
          back?.focus({ preventScroll: true });
          if (top !== null && back) scrollBy({ top: back.getBoundingClientRect().top - top, behavior: 'instant' });
        }
        showPictures();
        const left = questions();
        if (left !== before) tell(left ? `${left === 1 ? '1 question' : `${left} questions`} left.` : `Everything is answered. ${byId('read-save')?.textContent ?? byId('read-bar-says')?.textContent ?? ''}`);
      }
      // The hub has drawn all of it again: after an Undo, or because something changed elsewhere.
      document.addEventListener('fh:refreshed', () => {
        drawn.clear();
        for (const one of partsOf(document)) drawn.set(one.id, one.outerHTML);
        if (!page()) return;
        showPictures();
        showLost();
        showFix();
      });
      function focusTitle() {
        const title = byId('read-title');
        title?.focus({ preventScroll: true });
        title?.scrollIntoView({ block: 'nearest' });
      }

      // ---- To what is open, or refused ----
      function goTo(el) {
        for (let fold = el.closest('details'); fold; fold = fold.parentElement.closest('details')) fold.open = true;
        el.focus({ preventScroll: true });
        el.scrollIntoView({ block: 'center' });
      }
      function goToQuestion() {
        const open = page().querySelector('[data-read-open]');
        if (open) goTo(open.querySelector('p'));
      }

      // ---- The files again ----
      async function chooseAgain(input) {
        const file = input.files[0];
        if (!file) return;
        const n = Number(input.dataset.readAgain);
        await takeHere(n, file);
        hub.say(`${file.name} is there again.`, { brief: true });
        byId(`read-large-${n}`)?.focus({ preventScroll: true });
      }
      // Two receipts on one photo: this one gets its own, which is a file of the reading from here on.
      async function ownPhoto(input) {
        const file = input.files[0];
        if (!file) return;
        const n = Number(input.dataset.readOwn);
        try {
          const answer = await post('reading', { op: 'own_photo', id, n, name: file.name });
          page().dataset.files = JSON.stringify([...known(), { n: answer.file, kind: 'image', name: file.name }]);
          await takeHere(answer.file, file);
          await hub.refresh().catch(() => {});
          byId(`read-${n}-title`)?.focus({ preventScroll: true });
          sendCopies();
          tell('It has a photo of its own.');
        } catch (error) {
          hub.say(error.message, { bad: true });
        }
      }

      // ---- Asking the AI again ----
      // The files as they went out the first time, or null when one is not to be had here: their numbers count.
      function sameFiles() {
        const out = { files: [], resources: [] };
        for (const { n, resource } of known().slice(0, MOST)) {
          if (resource) out.resources.push(resource);
          else if (fileFor(n)) out.files.push(fileFor(n));
          else return null;
        }
        return out;
      }
      const pastedText = async () => ('pasted' in page().dataset ? (await hub.keptFiles(`${device()}-text`))[0]?.text() ?? '' : '');
      async function readOver(params, missing) {
        const files = sameFiles();
        const text = await pastedText();
        if (!files || ('pasted' in page().dataset && !text)) {
          hub.say(missing, { bad: true });
          return null;
        }
        const answer = await ask({ params: { ...params, text, ...(page().dataset.device && { key: page().dataset.device }) }, ...files });
        if (answer?.status === 'done') leaveFor(answer);
        return answer;
      }
      function readAgain(event) {
        event.preventDefault();
        readOver({ note: byId('read-hint').value.trim() }, 'It is not on this device. Read it again where it was chosen, or choose it on the read page.');
      }
      const readRest = (button) => readOver({ after: button.dataset.readRest, rest_of: id }, 'All pages are needed for that, and they are not on this device. Read the rest where it was chosen.');

      const FIX = `family-hub-fix:${user}:${id}`;
      // Set once the host has said that it does not remember what was read any more.
      let forgotten = false;
      function showFix() {
        const field = byId('read-fix');
        if (!field) return;
        try { field.value ||= localStorage.getItem(FIX) ?? ''; } catch { /* a browser that keeps nothing */ }
        if (field.value) byId('read-tell').open = true;
        const button = field.form.querySelector('[type=submit]');
        if (forgotten) {
          button.dataset.readAnew = '';
          button.textContent = 'Let the AI read it again with this';
        }
      }
      root.addEventListener('input', ({ target }) => {
        if (target.id !== 'read-fix') return;
        try { localStorage.setItem(FIX, target.value); } catch { /* a browser that keeps nothing */ }
      });
      async function tellAI(event) {
        event.preventDefault();
        const field = byId('read-fix');
        const fix = field.value.trim();
        if (!fix) {
          field.focus();
          tell('Write what is wrong or missing first.');
          return;
        }
        // The list goes along as it stands, with all she has changed.
        if (!await flush()) return;
        const params = { reading: id, fix };
        const anew = 'readAnew' in event.target.querySelector('[type=submit]').dataset;
        const answer = await ask(anew ? { params, ...(sameFiles() ?? {}) } : { params, conversation: page().dataset.conversation });
        if (answer?.status === 'expired') {
          forgotten = true;
          showFix();
          hub.say('The AI does not remember this letter any more. It can read it again with what you wrote.', { bad: true });
          field.form.querySelector('[type=submit]').focus();
        } else if (answer?.status === 'done') {
          forgotten = false;
          try { localStorage.removeItem(FIX); } catch { /* a browser that keeps nothing */ }
          // Said, and not to be put back into the field when the page is drawn again.
          byId('read-fix').value = '';
          delete byId('read-fix').form.dataset.dirty;
          await hub.refresh().catch(() => location.reload());
          byId('read-tell')?.removeAttribute('open');
          const news = [...page().querySelectorAll('.fh-read-entry:has(.fh-read-now), .fh-read-entry:has([data-read-note=taken_out])')];
          tell(news.length ? `${news.length === 1 ? '1 entry has' : `${news.length} entries have`} changed.` : 'The AI has changed nothing.');
          if (news.length) goTo(byId(`${news[0].id}-title`));
          else hub.say('The AI has changed nothing.');
        }
      }

      // ---- Back into the box, as a memory ----
      async function keepAsMemory() {
        const pictures = known().filter(({ n, kind, resource }) => kind === 'image' && !resource && fileFor(n)).map(({ n }) => fileFor(n));
        if (!pictures.length) {
          hub.say('The photo is on the device it was taken with. Choose it again first.', { bad: true });
          return;
        }
        // Without a place for them on this device they would be gone with the reading.
        if (!await hub.keepFiles('fh-capture-photos', pictures)) {
          hub.say('This browser has no room to take the photo along. Add it in the box itself.', { bad: true });
          return;
        }
        try {
          sessionStorage.setItem('fh-capture-begun', JSON.stringify({ line: page().dataset.hint, hand: { kind: 'memory', touched: 'kind' }, was: 'memory', photos: true, at: Date.now() }));
        } catch { /* a browser that keeps nothing */ }
        await post('do', { op: 'read_discard', id }).catch(() => null);
        location.assign(`${script.dataset.api.replace(/^\/v1|\/api$/g, '')}#fh-capture`);
      }

      // ---- Saving ----
      // `only` is one that was left out before. Asked first whether anything is open: a picture of a
      // passport is not to stay in the library because she put it away at a question.
      const tickets = new Map();
      async function save(button, only) {
        if (button.classList.contains('fh-busy')) return;
        button.classList.add('fh-busy');
        const back = () => button.classList.remove('fh-busy');
        try {
          if (fieldOf(document.activeElement ?? button)) commit(document.activeElement);
          const wrong = page().querySelector('[data-read-refused]');
          if (wrong) {
            goTo(controls(wrong)[0]);
            tell(wrong.querySelector('.fh-read-wrong').textContent);
            return;
          }
          if (!await flush()) {
            hub.say('There is no connection, so nothing was saved yet. What you changed is kept on this device.', { bad: true });
            return;
          }
          const op = { op: 'read_save', id, ...(only && { only }) };
          const first = await post('do', { ...op, check: true });
          if (first.open?.length) {
            await openQuestions(first.open);
            return;
          }
          const keep = (Array.isArray(first.keep) ? first.keep : []).map(Number);
          const lacks = keep.find((n) => !fileFor(n) && 'paper' in (page().querySelector(`[data-read-keeps="${n}"]`)?.dataset ?? {}));
          if (lacks) {
            const input = byId(`read-again-${lacks}`);
            if (input) goTo(input);
            hub.say(`${known()[lacks - 1].name} is not on this device, and it is what is to be filed. Choose it again.`, { bad: true });
            return;
          }
          const photos = {};
          const smaller = [];
          const { uploaded } = hub;
          for (const [i, n] of keep.entries()) {
            const file = fileFor(n);
            if (!file) continue;
            if (!own(n)) smaller.push(n);
            hub.say(keep.length === 1 ? `Uploading ${isPdf(file) ? 'the PDF' : 'the photo'}…` : `Uploading ${i + 1} of ${keep.length}…`, { stay: true });
            const owner = page().querySelector(`[data-read-keeps="${n}"]`)?.dataset.owner;
            // Without a category: whether it is a receipt or a passport is said when it is filed.
            photos[n] = await hub.upload(file, { owner, category: first.category?.[n] || null });
          }
          // Those the library had already are not to go with an Undo.
          const fresh = Object.values(photos).filter((one) => uploaded.has(one));
          // The same number until there was an answer: sent twice, it is saved once.
          const what = JSON.stringify(op);
          if (!tickets.has(what)) tickets.set(what, newKey().slice(8));
          const answer = await post('do', { ...op, photos, fresh, ...(smaller.length && { smaller }), once: tickets.get(what) });
          tickets.delete(what);
          if (answer.open?.length) {
            await openQuestions(answer.open);
            return;
          }
          fresh.forEach((one) => uploaded.delete(one));
          await hub.refresh().catch(() => location.reload());
          if (only) hub.say(answer.message ?? 'Added.', { undoOp: answer.undo, offered: answer.offer });
          else byId('fh-toast').hidden = true;
          focusTitle();
        } catch (error) {
          if (error.answer) {
            tickets.clear();
            await redraw();
          }
          const [, n, name] = /^(\d+)\.(\w*)$/.exec(error.answer?.field ?? '') ?? [];
          hub.say(error instanceof TypeError || error.lost ? 'The connection was lost. Nothing is saved twice: try again.' : error.message, { bad: true });
          const field = n && (byId(`read-${n}-f-${name}`) ?? groupAt(n, name)?.querySelector('input, select, textarea') ?? byId(`read-${n}-title`));
          if (field) goTo(field);
        } finally {
          back();
        }
      }
      // Something has become open that the page had not asked: Jonas typed the trip a minute ago.
      async function openQuestions(open) {
        byId('fh-toast').hidden = true;
        await redraw();
        goToQuestion();
        tell(`Nothing is saved yet. ${open.length === 1 ? '1 question is' : `${open.length} questions are`} open.`);
      }

      root.addEventListener('click', (event) => {
        const button = event.target.closest('button');
        if (!button || !page()?.contains(button)) return;
        const { readAnswer, readAbout, readBack, readLarge, readAdd } = button.dataset;
        if (readLarge) openLarge(Number(readLarge));
        else if (readAnswer) {
          const { n, key, value, calm } = JSON.parse(readAnswer);
          // What was no question can be taken back with a second tap.
          const off = calm && button.getAttribute('aria-pressed') === 'true';
          if (!off && button.getAttribute('aria-pressed') === 'true') return;
          for (const one of button.parentElement.querySelectorAll('[aria-pressed]')) one.setAttribute('aria-pressed', String(one === button && !off));
          change({ ...(n && { n }), answers: { [key]: off ? '' : value } });
        } else if (readAbout) {
          for (const one of button.parentElement.querySelectorAll('[aria-pressed]')) one.setAttribute('aria-pressed', String(one === button));
          change({ about: JSON.parse(readAbout) });
        } else if (readBack) {
          const { n, field, value } = JSON.parse(readBack);
          change({ n, fields: { [field]: value } });
        } else if (readAdd) save(button, Number(readAdd));
        else if (button.id === 'read-save') save(button);
        else if (button.id === 'read-go') goToQuestion();
        else if (button.id === 'read-rest') readRest(button);
        else if (button.id === 'read-memory') keepAsMemory();
      });

      // Said once, when she has come from the host's window.
      const SEEN = `fh-read-seen:${id}`;
      try {
        if (state() === 'open' && !sessionStorage.getItem(SEEN)) {
          sessionStorage.setItem(SEEN, '1');
          const all = page().querySelectorAll('.fh-read-entry').length;
          const open = questions();
          if (all) setTimeout(() => tell(`${all === 1 ? '1 entry' : `${all} entries`} to check${open ? `, ${open === 1 ? '1 question' : `${open} questions`}` : ''}.`), 700);
        }
      } catch { /* a browser that keeps nothing */ }
      showFix();
      findPictures();
      again();
    }
  }

  // ---- Recipes, shopping from them, and ideas for dinner ------------------------
})();
