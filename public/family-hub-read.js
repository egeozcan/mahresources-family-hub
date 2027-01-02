// The browser half of reading with AI: letters, cards and receipts, and recipes, shopping and
// dinners from them. It is loaded after family-hub.js, by pages that show one of these buttons or
// something that was read (env.reads in src/35-ui.lua). What goes to an AI, and when, is the
// host's window; this file starts it with mahAgent.run and shows what came back.
(() => {
  'use strict'; // or a function inside a block takes the place of one with the same name outside of it
  const hub = window.FamilyHub;
  const root = document.querySelector('.fh-hub');
  if (!hub || !root) return;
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
    if (!response.ok || !answer) throw Object.assign(new Error(answer?.error || 'The server did not accept that. Reload the page and try again.'), { answer, status: response.status, away: response.status === 401 || response.redirected });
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
      // What was pasted, with its lines. The field shows it in one line and cuts a letter off at 1,000 characters: `shown`
      // is what it made of it, and `cuts` what it had no room for: { at, left, text, glued }, where in the field it was cut
      // off, how many of the letters right before that are still there, and whether it was in the middle of a word.
      const NEAR = 20;
      let pasted = '';
      let shown = '';
      let cuts = [];
      let whole = [];
      let last = '';
      // While something is pasted: what is to be done once the field has it.
      let settle = null;
      let first = null;
      const forget = () => { pasted = shown = ''; cuts = whole = []; settle = null; };
      // The cuts after `more` letters were put where `from` to `to` were. The end of a letter goes with what stands before
      // it: when that is taken out, written over or undone, it is not to go either.
      const moved = (from, to, more) => cuts.map((one) => {
        const taken = Math.max(0, Math.min(to, one.at) - Math.max(from, one.at - one.left));
        const at = from >= one.at ? one.at : to < one.at ? one.at + more - (to - from) : from;
        return { ...one, at, left: one.left - taken, glued: one.glued && !taken };
      }).filter(({ left }) => left > 0);
      const follow = () => {
        settle?.();
        const now = line.value;
        if (now === last) return;
        const most = Math.min(now.length, last.length);
        let from = 0;
        while (from < most && now[from] === last[from]) from += 1;
        let same = 0;
        while (same < most - from && now[now.length - 1 - same] === last[last.length - 1 - same]) same += 1;
        cuts = now === shown ? whole : moved(from, last.length - same, now.length - same - from);
        last = now;
      };
      // What the field says, with these texts where they belong.
      const put = (texts) => {
        const field = (from, to) => line.value.slice(from, to).split(' / ').join('\n');
        let out = '';
        let from = 0;
        for (const { at, till = at, text, glued } of texts) {
          out += `${field(from, at)}${glued ? '' : '\n'}${text}\n`;
          from = till;
        }
        return (out + field(from)).trim();
      };
      // What was changed in the field since then counts.
      const words = () => {
        follow();
        return line.value === shown ? pasted : put(cuts);
      };
      // The end of `text` behind as many letters as `part` has.
      const behind = (text, part) => {
        let left = part.replace(/\s/g, '').length;
        let at = 0;
        for (; at < text.length && left; at += 1) if (/\S/.test(text[at])) left -= 1;
        return text.slice(at);
      };
      const showWay = () => {
        // It was about what was chosen before.
        first?.remove();
        first = null;
        box.toggleAttribute('data-pasted', Boolean(pasted));
        const some = photos.files.length;
        button.textContent = some && 'images' in box.dataset ? `Read what is on ${some === 1 ? 'it' : 'them'} with AI` : 'Read this text with AI';
      };
      line.addEventListener('paste', (event) => {
        const text = (event.clipboardData?.getData('text') ?? '').trim();
        if (!text || !pasted && text.length <= 300 && text.split('\n').length < 5) return;
        const { value, selectionStart: from, selectionEnd: to } = line;
        const before = words();
        cuts = moved(from, to, 0);
        settle = () => {
          settle = null;
          last = line.value;
          const till = last.length - (value.length - to);
          const rest = event.defaultPrevented ? '' : behind(text, last.slice(from, till));
          const early = cuts.filter(({ at }) => at <= from);
          const late = cuts.filter(({ at }) => at > from).map((one) => ({ ...one, at: one.at + till - from }));
          pasted = from === value.length ? `${before}\n${text}`.trim() : put([...early, { at: from, till, text }, ...late]);
          if (rest) early.push({ at: till, left: Math.min(NEAR, till - from || till) || 1, text: rest, glued: till > from });
          cuts = whole = [...early, ...late];
          shown = last;
          showWay();
        };
        // (A field that is full takes nothing and says nothing.)
        setTimeout(() => settle?.());
      }, true);
      line.addEventListener('beforeinput', ({ inputType }) => { if (inputType !== 'insertFromPaste') settle?.(); });
      line.addEventListener('input', () => {
        follow();
        if (line.value.trim()) return;
        forget();
        showWay();
      });
      photos.addEventListener('change', showWay);
      byId('fh-capture').addEventListener('reset', () => { forget(); setTimeout(showWay); });
      // Photos of a line that was begun before come back later than this script.
      new MutationObserver(showWay).observe(byId('fh-capture-photos-chosen'), { childList: true });
      async function readBox(part = false) {
        const files = 'images' in box.dataset ? [...photos.files] : [];
        const many = tooMany(files);
        if (many) {
          hub.say(many, { bad: true });
          return;
        }
        const text = pasted && words();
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
        if (!files.length && /^(https?:\/\/|www\.)\S+$/i.test(words)) {
          complain('That is only an address, and the AI cannot open it. Copy the text of the page and paste that.', text);
          if ('link' in start.dataset) wrong.append(' ', Object.assign(document.createElement('a'), { href: `${location.pathname.replace(/read$/, 'week')}?recipes=1&link=${encodeURIComponent(words)}#week-recipe`, textContent: 'Is it a recipe? Read it from its link' }));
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

    // ---- A list on paper, on the Shopping page ----
    root.addEventListener('click', (event) => event.target.closest('[data-read-list]')?.nextElementSibling.click());
    root.addEventListener('change', async (event) => {
      const picker = event.target;
      if (!picker.previousElementSibling?.matches('[data-read-list]') || !picker.files.length) return;
      const files = [...picker.files];
      picker.value = '';
      const many = tooMany(files);
      if (many) {
        hub.say(many, { bad: true });
        return;
      }
      const key = await putAside(files, '');
      const answer = await ask({ params: { key, note: 'This is a shopping list.', text: '' }, files });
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
            if (error.away) {
              hub.say(`You are signed out. ${kept ? 'What you changed is kept on this device, and sent when you open this page again.' : 'Leave this page open and sign in in another tab, or what you changed is lost.'}`, { bad: true });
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
          if (drawn.get(part.id) === part.outerHTML) {
            // (A tick that has changed nothing does not stand.)
            if (!waiting.length) for (const box of old.querySelectorAll('[data-read-on]')) box.checked = box.defaultChecked;
            continue;
          }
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
      let was = state();
      document.addEventListener('fh:refreshed', () => {
        drawn.clear();
        for (const one of partsOf(document)) drawn.set(one.id, one.outerHTML);
        if (!page()) return;
        // Saved, or taken back: it is another page now, and begins at its top.
        if (state() !== was) focusTitle();
        was = state();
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
        await post('do', { op: 'read_discard', id, fresh: stranded }).catch(() => null);
        location.assign(`${script.dataset.api.replace(/^\/v1|\/api$/g, '')}#fh-capture`);
      }

      // ---- Saving ----
      // `only` is one that was left out before. Asked first whether anything is open: a picture of a
      // passport is not to stay in the library because she put it away at a question.
      const tickets = new Map();
      // What was uploaded for a save that got no answer: it goes again when she discards the letter instead.
      let stranded = [];
      root.addEventListener('click', ({ target }) => {
        const button = stranded.length && target.closest('[data-fh-do*="read_discard"]');
        if (button) button.dataset.fhDo = JSON.stringify({ ...JSON.parse(button.dataset.fhDo), fresh: stranded });
      }, true);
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
          stranded = fresh;
          const answer = await post('do', { ...op, photos, fresh, ...(smaller.length && { smaller }), once: tickets.get(what) });
          tickets.delete(what);
          stranded = answer.open?.length || answer.again ? fresh : [];
          // `again`: the library had that photo, filed as something, and the page did not know.
          if (answer.open?.length || answer.again) {
            await openQuestions(answer.open ?? [], answer.again);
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
            stranded = [];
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
      async function openQuestions(open, again) {
        byId('fh-toast').hidden = true;
        await redraw();
        // With nothing to ask after all there is nowhere to go, and it is said where she sees it.
        if (again && !document.querySelector('#read [data-read-open]')) {
          hub.say(again);
          return;
        }
        goToQuestion();
        tell(again ?? `Nothing is saved yet. ${open.length === 1 ? '1 question is' : `${open.length} questions are`} open.`);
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
          // Not over what has been said meanwhile: `tell` clears it.
          if (all) speaking = setTimeout(() => tell(`${all === 1 ? '1 entry' : `${all} entries`} to check${open ? `, ${open === 1 ? '1 question' : `${open} questions`}` : ''}.`), 700);
        }
      } catch { /* a browser that keeps nothing */ }
      showFix();
      findPictures();
      again();
    }
  }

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
  // What an AI has found for the dinners or for a list stands in the address only. Whoever looks at Today in between comes
  // back without it, so the address is kept until it is used or not wanted.
  const PANELS = { needs: 'recipe-needs-form', ideas: 'plan-ideas-form' };
  const wayTo = (what) => `family-hub-go-on:${script.dataset.user ?? 0}:${what}`;
  const shown = {};
  function goOn() {
    for (const [what, id] of Object.entries(PANELS)) {
      const panel = document.getElementById(id);
      const line = root.querySelector(`[data-fh-go-on="${what}"]`);
      if (panel) sessionStorage.setItem(wayTo(what), location.pathname + location.search);
      else if (shown[what]) sessionStorage.removeItem(wayTo(what));
      shown[what] = Boolean(panel);
      const address = !panel && sessionStorage.getItem(wayTo(what));
      if (!line) continue;
      line.hidden = !address;
      if (address) line.firstElementChild.href = `${address}#${id}`;
    }
  }
  root.addEventListener('click', ({ target }) => {
    const never = target.closest('[data-fh-never-mind]');
    if (never) sessionStorage.removeItem(wayTo(never.dataset.fhNeverMind));
  });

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
    goOn();
    drawTold({ again: true });
  });
  showRead();
  showNeeds();
  goOn();
  const now = root.querySelector('[data-fh-read-now]');
  if (now) {
    inAddress('from', null);
    now.click();
  }
})();
