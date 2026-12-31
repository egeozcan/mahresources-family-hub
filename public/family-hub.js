// The browser half of the Family hub pages. src/35-ui.lua lists the attributes it
// reacts to; every change goes through one endpoint, api/do.
(() => {
  const script = document.currentScript;
  const api = script.dataset.api;
  const root = document.querySelector('.fh-hub');
  if (!root) return;

  const toast = document.getElementById('fh-toast');
  const status = document.getElementById('fh-status');
  const undoButton = document.getElementById('fh-undo');
  const offerButton = document.getElementById('fh-offer');
  const choices = document.getElementById('fh-choices');
  let undo = null;
  let offer = null;
  let timer = 0;
  let writing = 0;

  const csrf = () => document.querySelector('meta[name="csrf-token"]')?.content ?? '';

  // Whether an address is what she is looking at: this page, or this list of several.
  function isHere(url) {
    const to = new URL(url, location.href);
    if (to.pathname !== location.pathname || to.hash) return false;
    const list = to.searchParams.get('list');
    return to.search === location.search || (list !== null && list === document.getElementById('shop-add')?.elements.list?.value);
  }

  // ---- The status line -------------------------------------------------------
  // `offered` is { label, op }: something that may be done next, as a button of its own;
  // or { choices: [{ label, op }] }, the answers to a question in the message, or several
  // things that may be done next.
  // `brief` is for what she can see anyway: one low line, gone soon.
  let lastSaid = null;
  // How many were said: whoever takes long to answer sees that a newer one stands there.
  let sayings = 0;
  // What the Undo is about, in a few words, for when the message itself has made room.
  let about = '';
  const inShort = (text) => text.split(/\s+/).slice(0, 3).join(' ').replace(/( (is|the|a|on|in|to))+$/, '').replace(/[\s.,:;]+$/, '').slice(0, 30);
  // On the page already: then only down to it. The same place of another week is another page.
  function nearest(url) {
    const [, hash] = url.split('#');
    const week = new URL(url, location.href).searchParams.get('week');
    const other = week && week !== JSON.parse(document.getElementById('plan-form')?.dataset.fhArgs ?? '{}').week;
    return hash && !other && live().querySelector(`#${CSS.escape(hash)}`) ? `#${hash}` : url;
  }

  function say(message, options = {}) {
    const { undoOp = null, what = message, offered = null, url = null, urlText = 'Open', bad = false, brief = false } = options;
    let { stay = false } = options;
    lastSaid = { message, options };
    sayings++;
    undo = undoOp;
    undoButton.hidden = !undoOp;
    undoButton.textContent = 'Undo';
    // A pasted list is "4 lines", which its message begins with.
    about = message.match(/^\d+ (?:lines|entries)(?=:)/)?.[0] ?? inShort(what);
    const fits = ({ op }) => !op.photos || Boolean(document.getElementById('photos-panel'));
    offer = offered?.op && fits(offered) ? offered.op : null;
    const several = (offered?.choices ?? []).filter(fits);
    // What can be done with a file, the panel for photos that were just added for one, is worth
    // more than a moment.
    stay ||= [offer, ...several.map(({ op }) => op)].some((op) => op?.photos || op?.videos || op?.newer);
    offerButton.hidden = !offer;
    choices.hidden = !several.length;
    choices.replaceChildren(...several.map((choice) => {
      const button = document.createElement('button');
      Object.assign(button, { type: 'button', className: 'fh-btn', textContent: choice.label });
      button.addEventListener('click', () => take(choice.op, button));
      return button;
    }));
    offerButton.textContent = offered?.label ?? '';
    toast.classList.toggle('fh-toast--bad', bad);
    toast.classList.toggle('fh-toast--brief', brief);
    toast.classList.remove('fh-toast--tucked');
    keeps = stay;
    // Written a moment after the box is shown, or a screen reader skips it. Until then it is
    // not seen empty, and a box that is there already changes its words at once: photo after
    // photo of an upload is named, and nothing flickers between them.
    const shown = !toast.hidden && status.textContent !== '' && status.textContent !== message;
    toast.hidden = false;
    clearTimeout(writing);
    const write = () => {
      toast.style.opacity = '';
      status.textContent = message;
      if (url && !isHere(url)) {
        const link = document.createElement('a');
        link.href = nearest(url);
        link.textContent = urlText;
        status.append(' ', link);
      }
      clearOfTheEnd();
      uncover();
    };
    if (shown) {
      write();
    } else {
      status.textContent = '';
      toast.style.opacity = '0';
      writing = setTimeout(write, 30);
    }
    clearTimeout(timer);
    if (!bad && !stay) timer = setTimeout(hideToast, brief ? 3500 : 12000);
  }

  // She types the next line: the message goes, and only its Undo stays for the time it has
  // left, with a few words of what it takes back. One that waits for an answer stays as it is.
  let keeps = false;
  let correcting = false;
  function tuckToast() {
    if (toast.hidden || keeps || correcting) return;
    if (undo) {
      toast.classList.add('fh-toast--tucked');
      // Line after line in the box: whose job the last one is can still be said.
      toast.classList.toggle('fh-toast--asks', document.activeElement?.id === 'fh-capture-text');
      undoButton.textContent = about ? `Undo: ${about}` : 'Undo';
    } else hideToast();
  }

  // What she is likely to press next does not lie under the message: the day of the plan she is
  // in with the one after it, or else what is marked for that.
  function uncover() {
    // The next idea is where the last one was.
    if (document.activeElement?.closest('[data-fh-ideas]')) return;
    const day = document.activeElement?.closest('.fh-plan__day');
    const next = day?.nextElementSibling;
    const box = (next?.matches('.fh-plan__day') ? next : day ?? root.querySelector('[data-fh-uncovered]'))?.getBoundingClientRect();
    if (box && (day || box.top <= innerHeight)) scrollClear(box);
  }

  // Scrolls what stands in `box` above the message, but its beginning not out of sight.
  function scrollClear(box, most = Infinity) {
    const message = toast.getBoundingClientRect();
    if (toast.hidden || box.right < message.left || box.left > message.right) return;
    const over = Math.min(box.bottom + 8 - message.top, most);
    if (over > 0) scrollBy({ top: over, behavior: 'instant' });
  }

  // The keyboard of a phone lies over the end of the page, where the message stands: it moves up
  // by as much as that covers. A page she has zoomed into is smaller for another reason. And where Save stays at the end of
  // the screen, the message stands over that, unless there is room for it under it.
  const view = window.visualViewport;
  function clearOfTheEnd() {
    const covered = !view || (view.scale ?? 1) > 1.01 ? 0 : Math.round(innerHeight - view.height - view.offsetTop);
    const bar = root.querySelector('.fh-read-bar')?.getBoundingClientRect();
    const over = bar && bar.top < innerHeight && innerHeight - covered - bar.bottom < toast.offsetHeight + 24 ? Math.round(innerHeight - bar.top) : 0;
    toast.style.bottom = Math.max(covered, over) > 0 ? `calc(${over > covered ? '.5rem' : '1rem'} + ${Math.max(covered, over)}px)` : '';
  }
  // The line she types goes up to the top then: what it is read as stands under it, and both are
  // to be seen above the keyboard.
  // Some browsers lay the keyboard over the page, others make the whole window smaller.
  let keyboard = false;
  let tall = innerHeight;
  let wide = innerWidth;
  function raiseLine() {
    const line = document.activeElement?.closest('#fh-capture-text, [data-fh-reads] [name=text]');
    if (line) scrollBy({ top: line.getBoundingClientRect().top - (view?.offsetTop ?? 0) - 110, behavior: 'instant' });
  }
  function resized() {
    clearOfTheEnd();
    // Turned round, or another window.
    if (innerWidth !== wide) [tall, wide] = [innerHeight, innerWidth];
    tall = Math.max(tall, innerHeight);
    const open = tall - Math.min(innerHeight, view?.height ?? innerHeight) > 120 && (view?.scale ?? 1) <= 1.01;
    if (open && !keyboard) raiseLine();
    keyboard = open;
  }
  view?.addEventListener('resize', resized);
  addEventListener('resize', resized);
  // The next line, with the keyboard still there.
  root.addEventListener('focusin', () => { if (keyboard) requestAnimationFrame(raiseLine); });
  view?.addEventListener('scroll', clearOfTheEnd);
  addEventListener('scroll', () => { if (!toast.hidden) clearOfTheEnd(); }, { passive: true });

  // Whether the mouse went to the box. One that was there already, where a row was ticked,
  // and a finger that let go, did not.
  let hovered = false;
  toast.addEventListener('pointermove', (event) => { if (event.pointerType === 'mouse' && (event.movementX || event.movementY)) hovered = true; });
  toast.addEventListener('pointerleave', () => { hovered = false; });

  // Never takes the box away from somebody who is about to press Undo.
  function hideToast() {
    // Each key she types may call this: a timer that was forgotten would close the next message.
    clearTimeout(timer);
    if (toast.contains(document.activeElement) || hovered) {
      timer = setTimeout(hideToast, 1500);
      return;
    }
    toast.hidden = true;
    undo = null;
  }

  // ---- Talking to the server -------------------------------------------------
  async function post(op) {
    const body = JSON.stringify(op);
    const response = await fetch(`${api}/do`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': csrf() },
      body,
      // Sent to the end although she leaves the page; browsers allow that for short ones.
      keepalive: body.length < 20000,
    }).catch(() => null);
    // A proxy that answers for a server that is not there is no answer either.
    if (!response || [502, 503, 504].includes(response.status)) {
      throw Object.assign(new Error('The connection was lost. Check whether it was saved before you try again.'), { lost: true });
    }
    const answer = await response.json().catch(() => ({}));
    if (!response.ok || !answer.ok) {
      throw Object.assign(new Error(answer.error || 'The server did not accept that. Reload the page and try again.'), {
        url: answer.url,
        offer: answer.offer,
        field: answer.field,
        // The files were no pictures, and none of them was kept.
        none: answer.none,
        // Not the hub's own answer: she is signed out, or the page is from before that.
        away: answer.ok === undefined && (response.redirected || [401, 403].includes(response.status)),
      });
    }
    return answer;
  }

  // ---- The day a photo was taken ---------------------------------------------
  const localDay = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

  // A real day of the past as "2026-12-03", or null.
  function realDay(y, m, d) {
    const day = `${y}-${m}-${d}`;
    const date = new Date(`${day}T00:00:00Z`);
    if (Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== day) return null;
    // 1 January 1970 and 1980 are cameras that never had their clock set.
    return y < '1900' || day > localDay(new Date()) || day === '1970-01-01' || day === '1980-01-01' ? null : day;
  }

  // DateTimeOriginal of the TIFF block that starts at `start` as [day, time], or null.
  function tiffDay(view, start) {
    const order = view.getUint16(start);
    const little = order === 0x4949;
    if ((!little && order !== 0x4d4d) || view.getUint16(start + 2, little) !== 42) return null;
    const find = (at, wanted) => {
      for (let i = 0, n = view.getUint16(at, little); i < n; i++) {
        const entry = at + 2 + i * 12;
        if (view.getUint16(entry, little) === wanted) return view.getUint32(entry + 8, little);
      }
      return null;
    };
    const exif = find(start + view.getUint32(start + 4, little), 0x8769);
    const original = exif && find(start + exif, 0x9003);
    if (!original) return null;
    const text = String.fromCharCode(...new Uint8Array(view.buffer, start + original, 19));
    const [, y, m, d, time] = text.match(/^(\d{4}):(\d\d):(\d\d)(?: (\d\d:\d\d:\d\d))?/) ?? [];
    return y ? [realDay(y, m, d), time] : null;
  }

  // The time of those that have one, for the order in which they were taken.
  const times = new WeakMap();

  // A JPEG and a HEIC keep the block behind the word "Exif", near the beginning.
  async function exifDay(file) {
    const bytes = new Uint8Array(await file.slice(0, 256 * 1024).arrayBuffer());
    for (let i = bytes.indexOf(0x45); i >= 0 && i < bytes.length - 14; i = bytes.indexOf(0x45, i + 1)) {
      if (bytes[i + 1] !== 0x78 || bytes[i + 2] !== 0x69 || bytes[i + 3] !== 0x66 || bytes[i + 4] || bytes[i + 5]) continue;
      try {
        const [day, time] = tiffDay(new DataView(bytes.buffer), i + 6) ?? [];
        if (time) times.set(file, time);
        if (day) return day;
      } catch { /* a block that points outside of itself */ }
    }
    return null;
  }

  // IMG_20261203_101500.jpg, PXL_20261203…, IMG-20261203-WA0001.jpg, 2026-12-03 10.15.jpg
  function nameDay(name) {
    const [, y, , m, d] = name.match(/(?:^|\D)((?:19|20)\d\d)([-_.]?)(\d\d)\2(\d\d)(?=\D|\d{6}(?!\d)|$)/) ?? [];
    return y ? realDay(y, m, d) : null;
  }

  // The file's own date is not asked: a phone sets it to the day it was sent or copied.
  const days = new WeakMap();
  async function dayOf(file) {
    if (!days.has(file)) days.set(file, await exifDay(file).catch(() => null) ?? nameDay(file.name));
    return days.get(file);
  }

  // The same for a picture of the library, { id, v, names }: only the beginning of its file is
  // read. "" when the file says nothing, and undefined when it could not be asked.
  const BEGINNING = 128 * 1024;
  async function libraryDay({ id, v, names }) {
    try {
      const response = await fetch(`/v1/resource/view?${new URLSearchParams({ id, v })}`, { headers: { Range: `bytes=0-${BEGINNING - 1}` } });
      if (!response.ok && response.status !== 404) return undefined;
      const parts = [];
      // A server that knows no parts sends all of it.
      const reader = response.ok && response.body.getReader();
      for (let size = 0; reader && size < BEGINNING;) {
        const { done, value } = await reader.read();
        if (done) break;
        parts.push(value);
        size += value.length;
      }
      if (reader) reader.cancel().catch(() => {});
      return await exifDay(new Blob(parts)) ?? names.map(nameDay).find(Boolean) ?? '';
    } catch {
      return undefined;
    }
  }

  // { id: day } of those that could be asked, a few files at a time.
  async function libraryDays(photos) {
    const found = {};
    const left = [...photos];
    await Promise.all(Array.from({ length: 4 }, async () => {
      while (left.length) {
        const photo = left.shift();
        const day = await libraryDay(photo);
        if (day !== undefined) found[photo.id] = day;
      }
    }));
    return found;
  }

  // The days of the chosen photos that know theirs. Which one becomes the memory's is
  // decided by the server alone (M.day_for in src/55-memories-save.lua), the same way for
  // what the form shows and for what is saved. Where no file knows it, the library may: a
  // photo that is in the album already has a day there, and the form shows that one.
  const daysOf = async (files) => {
    const own = (await Promise.all([...files].map(dayOf))).filter(Boolean);
    return own.length ? own : (await Promise.all([...files].map(albumDay))).filter(Boolean);
  };
  const albumDays = new WeakMap();
  // By the hash the library knows a file by. A browser makes one on a safe address only; on
  // another one the day that is shown is kept all the same (days_of in the same file).
  async function albumDay(file) {
    if (!crypto.subtle) return null;
    if (!albumDays.has(file)) {
      albumDays.set(file, (async () => {
        const hash = [...new Uint8Array(await crypto.subtle.digest('SHA-1', await file.arrayBuffer()))].map((n) => n.toString(16).padStart(2, '0')).join('');
        return (await (await fetch(`${api}/known?${new URLSearchParams({ hash })}`)).json()).day ?? null;
      })().catch(() => null));
    }
    return albumDays.get(file);
  }

  // Whether the browser cannot show a file that it should be able to: a damaged one. Of
  // the kinds that not every browser reads, HEIC above all, only the server can tell.
  const damaged = new WeakMap();
  async function findDamage(file) {
    if (!/^image\/(jpeg|png|gif|webp|bmp)$/.test(file.type)) return false;
    const url = URL.createObjectURL(file);
    const image = new Image();
    try {
      await new Promise((resolve, reject) => {
        image.onload = resolve;
        image.onerror = reject;
        image.src = url;
      });
      // A panorama can be too large for a phone to unpack, and is fine all the same.
      if (image.naturalWidth * image.naturalHeight < 5e7) await image.decode();
      return false;
    } catch {
      return true;
    } finally {
      URL.revokeObjectURL(url);
    }
  }
  function isDamaged(file) {
    if (!damaged.has(file)) damaged.set(file, findDamage(file));
    return damaged.get(file);
  }

  const isPicture = (file) => (file.type ? file.type.startsWith('image/') : /\.hei[cf]$/i.test(file.name));

  // ---- The photos chosen for a form ------------------------------------------
  // The browser forgets what a file field held when more are picked: it is kept here, and
  // the new ones are added. Below the field they stand small, each with a way out.
  const held = new WeakMap();

  // They are kept on the device until they are saved or taken out again: a call in between, or
  // the way to another page, loses none. For the account that chose them, and for a day; what a
  // reading was made from is kept under a key of its own (`reading-…`), as long as the reading.
  const SHELF_MOST = 150 * 1024 * 1024;
  const onShelf = (at) => `${script.dataset.user ?? 0}:${typeof at === 'string' ? at : `${at.id}${at.form?.dataset.fhThen ? at.form.dataset.fhArgs : ''}`}`;
  const shelves = (at) => typeof at === 'string' || ['memory-photos', 'fh-capture-photos'].includes(at.id);
  async function shelf(work) {
    const db = await new Promise((resolve, reject) => {
      const opened = indexedDB.open('family-hub', 1);
      opened.onupgradeneeded = () => opened.result.createObjectStore('photos');
      opened.onsuccess = () => resolve(opened.result);
      opened.onerror = () => reject(opened.error);
    });
    try {
      return await new Promise((resolve, reject) => {
        const change = db.transaction('photos', 'readwrite');
        const asked = work(change.objectStore('photos'));
        change.oncomplete = () => resolve(asked?.result);
        change.onabort = () => reject(change.error);
      });
    } finally {
      db.close();
    }
  }
  // One after the other: what was taken out last is not put back by a slower write. A browser
  // that keeps nothing, or has no room, is no reason to stop.
  let shelving = Promise.resolve();
  function inTurn(work) {
    shelving = shelving.then(() => shelf(work)).catch(() => undefined);
    return shelving;
  }
  // `at` is the field, or the key of a reading. Answers whether they are kept.
  async function keepFiles(at, files) {
    if (!shelves(at)) return false;
    const kept = files.length > 0 && files.reduce((sum, file) => sum + file.size, 0) <= SHELF_MOST;
    const done = await inTurn((store) => (kept ? store.put({ at: Date.now(), files }, onShelf(at)) : store.delete(onShelf(at))));
    return kept && done !== undefined;
  }
  const keptFiles = async (at) => (await inTurn((store) => store.get(onShelf(at))))?.files ?? [];
  inTurn((store) => {
    store.openCursor().onsuccess = ({ target: { result: at } }) => {
      if (!at) return;
      if (Date.now() - at.value.at > (/^\d+:reading-/.test(at.key) ? 7 : 1) * 864e5) at.delete();
      at.continue();
    };
  });

  const sameFile = (a, b) => a.name === b.name && a.size === b.size && a.lastModified === b.lastModified;

  function setPhotos(input, files) {
    const all = new DataTransfer();
    files.forEach((file) => all.items.add(file));
    input.files = all.files;
    held.set(input, files);
    keepFiles(input, files);
    showPicked(input);
  }

  function smallPhoto(file) {
    const item = document.createElement('li');
    item.file = file;
    const image = new Image();
    image.alt = '';
    image.decoding = 'async';
    const url = URL.createObjectURL(file);
    image.onload = () => URL.revokeObjectURL(url);
    // HEIC, in most browsers: then the name says which it is.
    image.onerror = () => {
      URL.revokeObjectURL(url);
      const name = document.createElement('span');
      name.textContent = file.name;
      image.replaceWith(name);
    };
    image.src = url;
    const button = document.createElement('button');
    button.type = 'button';
    button.setAttribute('aria-label', `Remove ${file.name}`);
    button.innerHTML = '<span aria-hidden="true">×</span>';
    item.append(image, button);
    return item;
  }

  function showPicked(input) {
    const files = held.get(input) ?? [];
    const list = document.getElementById(`${input.id}-chosen`);
    // What stays is not touched, or the button in use would lose the focus.
    const items = [...list.children];
    items.filter(({ file }) => !files.includes(file)).forEach((item) => item.remove());
    list.append(...files.filter((file) => !items.some((item) => item.file === file)).map(smallPhoto));
    // The camera of the capture box has no "No videos" beside it: it says so to who needs it.
    const word = files.every(isPicture) ? 'photo' : 'file';
    const told = [files.length && `${files.length === 1 ? `1 ${word}` : `${files.length} ${word}s`} chosen.`, input.hidden && filmsOf(input).files.length && 'No videos.'];
    document.getElementById(`${input.id}-count`).textContent = told.filter(Boolean).join(' ');
  }

  // Before anything else reads the field.
  root.addEventListener('change', (event) => {
    const input = event.target;
    if (!input.matches('[data-fh-photos]')) return;
    const files = held.get(input) ?? [];
    setPhotos(input, [...files, ...[...input.files].filter((file) => !files.some((one) => sameFile(one, file)))]);
    // She sees what she has chosen, and not only that the form has grown.
    if (input.files.length) document.getElementById(`${input.id}-chosen`).scrollIntoView({ block: 'nearest' });
  }, true);
  root.addEventListener('click', (event) => {
    const list = event.target.closest('button')?.closest('.fh-chosen');
    if (!list) return;
    const input = document.getElementById(list.id.replace(/-chosen$/, ''));
    const item = event.target.closest('li');
    const at = [...list.children].indexOf(item);
    setPhotos(input, held.get(input).filter((file) => file !== item.file));
    input.dispatchEvent(new Event('change', { bubbles: true }));
    (list.children[Math.min(at, list.children.length - 1)]?.querySelector('button')
      ?? (input.hidden ? document.getElementById('fh-capture-photo') : input)).focus();
  });
  root.addEventListener('reset', (event) => event.target.querySelectorAll('[data-fh-photos]').forEach((input) => {
    films.delete(input.id);
    setPhotos(input, []);
  }));

  // ---- Videos ----------------------------------------------------------------
  // The album is made of pictures. A video chosen with them can go into the library with one
  // tap, and with the memory: with the one just saved, or the one that is saved next. By the id
  // of the file field: { files, ids }, the ones still here and the ones uploaded already.
  const films = new Map();
  const filmsOf = (input) => films.get(input.id) ?? { files: [], ids: [] };
  const isFilm = (file) => file.type.startsWith('video/');
  const names = (some) => some.map((file) => file.name).join(', ');
  function keepFilms(input, some) {
    const { files, ids } = filmsOf(input);
    if (some.length) films.set(input.id, { files: [...files, ...some.filter((file) => !files.some((one) => sameFile(one, file)))], ids });
  }
  // The memory whose panel a file field is in.
  const noteOf = (input) => (input.form?.dataset.fhForm === 'memory_edit' ? JSON.parse(input.form.dataset.fhArgs).id : undefined);
  const filmOffer = (input, note = noteOf(input)) => {
    const { files } = filmsOf(input);
    return files.length ? { label: files.length === 1 ? 'Put the video into the library' : `Put the ${files.length} videos into the library`, op: { videos: files, field: input.id, note } } : null;
  };

  // Says why files were left out, and where a video can go instead.
  function sayLeftOut(files, input) {
    const videos = files.filter(isFilm);
    const others = files.filter((file) => !isFilm(file));
    const told = [];
    if (others.length) told.push(`${names(others)} ${others.length === 1 ? 'is not a picture and was' : 'are not pictures and were'} left out.`);
    if (videos.length) {
      keepFilms(input, videos);
      showPicked(input);
      told.push(`${names(videos)} ${videos.length === 1 ? 'is a video and was' : 'are videos and were'} left out: this form takes photos only.`);
    }
    // Said of the videos only: a later "broken.jpg is not a picture" is about something else.
    say(told.join(' '), { bad: true, offered: videos.length ? filmOffer(input) : null });
  }

  // Large, so it says how far it is. fetch does not know that.
  function uploadFilm(file, day, owner) {
    const form = new FormData();
    form.append('resource', file);
    form.append('Name', file.name);
    if (owner) form.append('OwnerId', owner);
    form.append('Meta', JSON.stringify({ taken_on: day }));
    return new Promise((resolve, reject) => {
      const request = new XMLHttpRequest();
      request.open('POST', '/v1/resource');
      request.setRequestHeader('X-CSRF-Token', csrf());
      request.setRequestHeader('Accept', 'application/json');
      let told = -1;
      request.upload.onprogress = ({ loaded, total }) => {
        const tenth = Math.floor((loaded / total) * 10);
        if (tenth === told) return;
        told = tenth;
        say(tenth < 10 ? `Uploading ${file.name}… ${tenth * 10} %` : `${file.name} is there. One moment…`, { stay: true });
      };
      request.onerror = () => reject(new Error(`The connection was lost while uploading ${file.name}. Try again.`));
      request.onload = () => {
        let answer = null;
        try { answer = JSON.parse(request.responseText); } catch { /* a page that says no */ }
        const known = answer?.details?.[0]?.existingResourceId;
        if (request.status < 300 && answer) resolve({ id: (Array.isArray(answer) ? answer[0] : answer).ID, fresh: true });
        else if (known) resolve({ id: known });
        else reject(new Error(request.status === 413 ? `${file.name} is larger than this server takes.` : `${file.name} could not be uploaded.`));
      };
      request.send(form);
    });
  }

  async function sendVideos({ videos, field, note }, button) {
    const input = document.getElementById(field);
    const op = { op: 'videos_add', ids: [], fresh: [], note, next: !note && films.has(field) };
    // An account that may only write what is somebody's names an owner, as for a photo.
    const owner = script.dataset.limited === undefined ? null : input?.form.querySelector('[name="person_ids[]"]:checked, [name="person_ids[]"]')?.value;
    const done = await act(async () => {
      for (const file of videos) {
        say(`Uploading ${file.name}…`, { stay: true });
        try {
          const { id, fresh } = await uploadFilm(file, nameDay(file.name) ?? localDay(new Date(file.lastModified)), owner);
          op.ids.push(id);
          if (fresh) op.fresh.push(id);
        } catch (error) {
          throw Object.assign(error, { offer: { label: 'Try again', op: { videos, field, note } } });
        }
      }
      return op;
    }, button);
    if (!done || !films.has(field)) return;
    const { files, ids } = films.get(field);
    // Not saved with a memory yet: with the one that is saved next.
    films.set(field, { files: files.filter((file) => !videos.includes(file)), ids: note ? ids : [...ids, ...op.ids] });
  }

  // Takes the files out of a field that are no pictures, and returns them.
  async function sift(input) {
    const wrong = new Set();
    for (const file of [...input.files]) {
      if (!isPicture(file) || await isDamaged(file)) wrong.add(file);
    }
    // The page may have been drawn again meanwhile, or she chose others.
    const field = document.getElementById(input.id) ?? input;
    const out = [...field.files].filter((file) => wrong.has(file));
    if (out.length) setPhotos(field, [...field.files].filter((file) => !wrong.has(file)));
    return out;
  }

  // What a file field holds, when it counts.
  const photosOf = (form) => [...form.querySelectorAll('[data-fh-photos]')].filter((input) => !input.parentElement.closest('[hidden]'));

  const keepsPhotos = (form) => form.id !== 'fh-capture' || !['shopping', 'dinner'].includes(form.elements.kind.value);

  // Uploaded from this page and in nothing that was saved yet: these go again when the
  // save is undone, or when the server finds that they are no pictures.
  const uploaded = new Set();

  // `category` is the photos' one unless another is named, or none (null).
  async function upload(file, { owner, category = script.dataset.photoCategory }) {
    const taken = await dayOf(file);
    const form = new FormData();
    form.append('resource', file);
    form.append('Name', file.name);
    if (category) form.append('ResourceCategoryId', category);
    // Whose it is, is written with the memory. A picture that is there already would be
    // linked to this owner and look like a new one, so only an account that may not
    // upload without an owner names one: whose it is, or else the group it is limited to.
    const { limited } = script.dataset;
    const whose = limited && (owner || limited);
    if (whose) form.append('OwnerId', whose);
    if (taken) form.append('Meta', JSON.stringify({ taken_on: taken }));
    const response = await fetch('/v1/resource', {
      method: 'POST',
      headers: { 'X-CSRF-Token': csrf(), Accept: 'application/json' },
      body: form,
    });
    const answer = await response.json().catch(() => null);
    if (response.ok) {
      const { ID, OwnerId, ownerId } = Array.isArray(answer) ? answer[0] : answer;
      if (!limited || String(OwnerId ?? ownerId) === String(whose)) uploaded.add(ID);
      return ID;
    }
    // The same picture is already in the library: use that one.
    const known = answer?.details?.[0]?.existingResourceId;
    if (known) return known;
    throw new Error(`${file.name} could not be uploaded.`);
  }

  // One after the other: a phone on a slow line gets further that way, and the same
  // picture chosen twice is found the second time. What was uploaded before a failure
  // is in the library already, and is found there when she tries again. In the order they were
  // taken, which is then the one of their ids: the library keeps the day alone.
  async function uploadAll(chosen, about) {
    const ids = [];
    const taken = {};
    const at = new Map();
    for (const file of chosen) at.set(file, `${await dayOf(file) ?? '9'} ${times.get(file) ?? '9'}`);
    const files = [...chosen].sort((a, b) => (at.get(a) < at.get(b) ? -1 : Number(at.get(a) > at.get(b))));
    for (const [i, file] of files.entries()) {
      say(files.length === 1 ? 'Uploading the photo…' : `Uploading photo ${i + 1} of ${files.length}…`, { stay: true });
      try {
        ids.push(await upload(file, about));
        if (await dayOf(file)) taken[ids.at(-1)] = await dayOf(file);
      } catch (error) {
        const kept = ids.length ? ` ${ids.length === 1 ? 'The one before it is' : `The ${ids.length} before it are`} in the library already.` : '';
        // Then it is not the file, and to leave it out helps nobody.
        const offline = error instanceof TypeError;
        const why = offline ? `The connection was lost while uploading ${file.name}.` : error.message;
        throw new Error(`${why} Nothing was written down yet.${kept} Try again${offline ? '' : ', or choose the photos without it'}.`);
      }
    }
    return { ids, taken };
  }

  // ---- Rendering again -------------------------------------------------------
  const live = () => document.getElementById('fh-live');

  // Where the reader was: the control itself when it has an id, else its row. In a field
  // also the cursor.
  function place() {
    const el = document.activeElement;
    if (!live().contains(el)) return null;
    const rows = [...live().querySelectorAll('[data-key]')];
    const row = el.closest('[data-key]');
    const cursor = el.matches('textarea, input[type=text]') && [el.selectionStart, el.selectionEnd];
    const pop = el.closest('.fh-pop');
    // From the "+" of a cell of the week, far from the button of that panel: what is there
    // already, to know the new row by.
    const there = pop?.querySelector('.fh-pop__body')?.style.top ? new Set(rows.map((r) => r.dataset.key)) : null;
    return { id: el.id, index: rows.indexOf(row), section: el.closest('section')?.id, cursor, key: row?.dataset.key, pop: pop?.id, there, asked: Boolean(el.closest('.fh-question')) };
  }

  function restorePlace(at) {
    if (!at || (document.activeElement !== document.body && document.activeElement)) return;
    let target = at.id ? document.getElementById(at.id) : null;
    // The panel closes: back to the row it was about, or to the button that opened it, as of
    // the dinner of a day.
    if (at.pop && (!target || target.closest('.fh-pop:not([open])'))) {
      const same = at.key && [...live().querySelectorAll('[data-key]')].find((row) => row.dataset.key === at.key);
      target = same?.querySelector('.fh-pop--quiet > summary') ?? document.getElementById(at.pop)?.querySelector('summary');
    }
    const added = at.there && target && [...target.closest('.fh-week__col')?.querySelectorAll('[data-key]') ?? []].find((row) => !at.there.has(row.dataset.key));
    if (added) {
      added.classList.add('fh-item--new');
      // Not on its link: the host opens the card of an entry that has the focus, over the days around it.
      target = added.querySelector('.fh-pop--quiet > summary') ?? added.querySelector('.fh-item__main a') ?? target;
    }
    if (!target && at.section) {
      const section = document.getElementById(at.section);
      const rows = [...live().querySelectorAll('[data-key]')].filter((r) => section?.contains(r));
      const all = [...live().querySelectorAll('[data-key]')];
      const next = all[at.index];
      // A button that belongs to no row is gone with what it did: to the heading then.
      const row = at.index < 0 ? null : rows.includes(next) ? next : rows[rows.length - 1];
      target = row?.querySelector('button, a, input, summary') ?? section?.querySelector('h2');
      if (target?.tagName === 'H2') target.tabIndex = -1;
    }
    // An answered question gives way to the next one, and after the last to what follows.
    if (at.asked) {
      target = document.getElementById('kin-question-text') ?? target ?? live().querySelector('h2');
      if (target?.tagName === 'H2') target.tabIndex = -1;
    }
    target?.focus({ preventScroll: true });
    // A long panel was scrolled to its button, and so was a question with many answers.
    if (at.asked || at.pop && (!at.there || added)) intoView(target);
    if (at.cursor && target?.id === at.id) target.setSelectionRange(...at.cursor);
  }

  function intoView(el) {
    const box = el?.getBoundingClientRect();
    if (box && (box.top < 60 || box.bottom > innerHeight - 90)) el.scrollIntoView({ block: 'center' });
  }

  // The next question stands where the last one was: a second tap that comes too soon is no answer to it.
  function holdQuestion() {
    const buttons = [...live().querySelectorAll('.fh-question button')];
    buttons.forEach((button) => { button.disabled = true; });
    setTimeout(() => buttons.forEach((button) => { button.disabled = false; }), 600);
  }

  function changed(el) {
    if (el.matches('[type=checkbox], [type=radio]')) return el.checked !== el.defaultChecked;
    if (el.matches('select')) return el.selectedIndex !== Math.max(0, [...el.options].findIndex((o) => o.defaultSelected));
    return el.matches('textarea, input:not([type=hidden], [type=file])') && el.value !== el.defaultValue;
  }

  // A name or a rhythm belongs to all of them: with one of those changed there is no
  // "this time" to save.
  function spans(form) {
    // Further weekdays are for what comes every week.
    const days = form?.querySelector('[data-fh-weekly]');
    if (days) {
      days.hidden = form.elements.repeats.value !== 'weekly';
      // "Every Fri" once the day in the form is a Friday: that one needs no box.
      const date = form.elements.date;
      const own = date?.value && date.value !== date.defaultValue ? String(new Date(`${date.value}T00:00`).getDay()) : days.dataset.fhWeekly;
      // Of what came every day each weekday has a box, and she says which of them stay.
      const all = days.dataset.fhWeekly === 'all';
      if (all) for (const input of days.querySelectorAll('input')) input.disabled = days.hidden;
      for (const day of all ? [] : days.querySelectorAll('input')) {
        const label = day.closest('label');
        label.hidden = day.value === own;
        // One that is on that day already stays as it is.
        day.disabled = days.hidden || (label.hidden && !day.defaultChecked);
        if (label.hidden) days.querySelector('p').textContent = `Every ${label.textContent.trim()}, and as well on`;
      }
    }
    const once = form?.querySelector('[name=span][value=once]');
    if (!once) return;
    // Another place or name may be for one time of an event.
    const here = JSON.parse(form.dataset.fhArgs ?? '{}');
    const single = here.rule === 'event_date' && here.only && !here.day ? ['name', 'location'] : [];
    const all = [...form.querySelectorAll('.fh-about :is(input, select), .fh-every :is(input, select)')].some((el) => !single.includes(el.name) && changed(el));
    once.hidden = all;
    // Another day or rhythm is for one of its weekdays, and all the rest may be for each of them.
    const each = form.querySelector('[name=span][value=all]');
    if (each) each.hidden = [form.elements.date, form.elements.repeats, ...form.querySelectorAll('[name="also[]"]:enabled')].some((el) => el && changed(el));
    const main = each && !each.hidden ? each : form.querySelector('[name=span][value=every]');
    for (const button of form.querySelectorAll('[name=span]:not([value=once])')) button.classList.toggle('fh-btn--main', all && button === main);
  }
  // "Every month on the fourth Tuesday" is about the day in the form.
  const ORDER = ['first', 'second', 'third', 'fourth', 'fifth'];
  function rhythms(form) {
    const iso = form?.elements.date?.value || form?.elements.day?.value;
    const monthly = [...form?.querySelectorAll('[name=repeats] option[value^="month_"]') ?? []];
    if (!iso || !monthly.length) return;
    const day = new Date(`${iso}T00:00`);
    for (const option of monthly) {
      // Hardly anything comes on every fifth Monday: only offered where that is so already.
      const fifth = option.value === 'month_weekday' && day.getDate() > 28 && !option.selected;
      option.hidden = fifth;
      option.disabled = fifth;
      option.textContent = `Every month on the ${option.value === 'month_last' ? 'last' : ORDER[Math.ceil(day.getDate() / 7) - 1]} ${day.toLocaleDateString('en-GB', { weekday: 'long' })}`;
    }
  }
  // On another day the two buttons say what each of them does.
  function saves(form) {
    const once = form?.querySelector('[name=span][value=once]');
    const date = form?.elements.date;
    if (!once || !date || !JSON.parse(form.dataset.fhArgs ?? '{}').only) return;
    const every = form.querySelector('[name=span][value=every]');
    for (const button of [once, every]) button.dataset.fhSays ??= button.textContent;
    const day = date.value && date.value !== date.defaultValue ? new Date(`${date.value}T00:00`) : null;
    const said = (options) => day.toLocaleDateString('en-GB', options).replace(',', '');
    once.textContent = day ? `Only ${said({ weekday: 'short', day: 'numeric', month: 'short' })}` : once.dataset.fhSays;
    every.textContent = day && form.elements.repeats?.value === 'weekly' ? `${said({ weekday: 'short' })} from now on` : every.dataset.fhSays;
  }
  // "Which day?" of a daily chore goes for the whole panel: its fields, "Pause" and "Stop after" are about the day
  // chosen there, and the buttons name it.
  function pickDay(radio) {
    const days = radio.closest('[data-fh-days]');
    const panel = radio.closest('.fh-pop__body');
    if (!days || !panel) return;
    const first = days.querySelector('input');
    const was = days.dataset.fhDays || first.value;
    const said = [...days.querySelectorAll('input')].find((one) => one.value === was).dataset.fhName;
    if (was === radio.value) return;
    days.dataset.fhDays = radio.value;
    const day = (iso) => new Date(`${iso}T00:00Z`);
    const later = (iso, n) => new Date(day(iso).getTime() + n * 864e5).toISOString().slice(0, 10);
    const by = (day(radio.value) - day(was)) / 864e5;
    for (const el of panel.querySelectorAll('[data-fh-args], [data-fh-do]')) {
      for (const key of ['fhArgs', 'fhDo']) if (el.dataset[key]) el.dataset[key] = el.dataset[key].replaceAll(`"${was}"`, `"${radio.value}"`);
    }
    for (const field of panel.querySelectorAll('input[type=date][name=date]')) {
      if (field.min) field.min = later(radio.value, 1);
      if (field.defaultValue !== was) continue;
      const untouched = field.value === was;
      field.defaultValue = radio.value;
      if (untouched) field.value = radio.value;
      saves(field.form);
    }
    const renamed = (text) => text.replaceAll(said, radio.dataset.fhName);
    for (const button of panel.querySelectorAll('[data-fh-do], [name=span]')) {
      button.textContent = renamed(button.textContent);
      if (button.dataset.fhSays) button.dataset.fhSays = renamed(button.dataset.fhSays);
      if (button.ariaLabel) button.ariaLabel = renamed(button.ariaLabel);
    }
    // "1 week, until Mon 18 Jan" counts from that day.
    for (const button of panel.querySelectorAll('.fh-pause [name=stop]')) {
      if (!/^\d+ weeks?, until /.test(button.textContent)) continue;
      const until = later(button.value.slice(0, 10), by);
      button.value = until + button.value.slice(10);
      const says = new Date(`${until}T00:00`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' }).replace(',', '');
      const year = / \d{4}$/.test(button.textContent) ? ` ${until.slice(0, 4)}` : '';
      button.textContent = button.textContent.replace(/until .*$/, `until ${says}${year}`);
    }
  }
  root.addEventListener('change', ({ target }) => { if (target.matches('[data-fh-days] input')) pickDay(target); });
  for (const type of ['input', 'change']) {
    root.addEventListener(type, (event) => {
      spans(event.target.form);
      saves(event.target.form);
      if (event.target.name === 'date') rhythms(event.target.form);
    });
  }

  // Where a field is found again in the next render.
  function address(form, el) {
    if (el.id) return `#${CSS.escape(el.id)}`;
    const value = el.type === 'radio' ? `[value="${CSS.escape(el.value)}"]` : '';
    return `#${CSS.escape(form.id)} [name="${CSS.escape(el.name)}"]${value}`;
  }

  // The live part as the server last sent it, and the number of the newest render.
  let shown = live().outerHTML;
  let drawnAt = Date.now();
  const seen = (html) => html.replace(/data-fh-version="\d*"/, '');
  let turn = 0;
  let drawing = false;

  // A button that is drawn anew between the press and the release never hears the click:
  // the page waits until the finger is up.
  let released = Promise.resolve();
  document.addEventListener('pointerdown', () => {
    released = new Promise((resolve) => {
      const up = () => setTimeout(resolve, 50);
      // Should the release never be told, the page does not wait for ever.
      setTimeout(resolve, 3000);
      for (const name of ['pointerup', 'pointercancel']) addEventListener(name, up, { once: true, capture: true });
    });
  }, true);

  // An open panel, or words she is typing, are not drawn anew because of somebody else.
  let typedAt = 0;
  const occupied = () => Boolean(live().querySelector('.fh-pop[open], .fh-reveal[open] form'))
    || (Date.now() - typedAt < 20000 && Boolean(document.activeElement?.closest('#fh-live form')));

  // ---- A shopping list in use ------------------------------------------------
  // A row that moves is a row that is missed: while somebody is at the list, each stays
  // where it is, a ticked one struck through. The rows go to where the server has them
  // when nobody has touched the page for a while, or it is put away.
  const STILL = 30000;
  let touched = 0;
  // Whether rows on the page wait to be moved, and whether the next render follows a change
  // made here that was no tick: then what is new may stand in its place at once.
  let parked = false;
  let own = false;
  // The basket was cleared, or another order chosen: each row goes where it belongs.
  let settled = false;
  for (const type of ['pointerdown', 'touchmove', 'wheel', 'keydown']) {
    document.addEventListener(type, () => { touched = Date.now(); }, { capture: true, passive: true });
  }
  const inUse = () => Date.now() - touched < STILL;
  const rowsOf = (part) => [...part?.querySelectorAll('.fh-buys > [data-key]') ?? []];
  // The same with the names of the aisles between them.
  const linesOf = (part) => [...part?.querySelectorAll('.fh-aisle, .fh-buys > [data-key]') ?? []];
  const isAisle = (line) => line?.matches('.fh-aisle') ?? false;
  const keyOf = (line) => line.dataset.key ?? line.id;
  const isTicked = (row) => row.querySelector('.fh-buy__tick')?.getAttribute('aria-checked') === 'true';

  // What somebody else took off the list.
  function gone(row) {
    const left = row.cloneNode(true);
    const tick = left.querySelector('.fh-buy__tick');
    if (!tick.matches('button') || tick.disabled) return left;
    left.querySelector('.fh-pop')?.remove();
    tick.disabled = true;
    tick.setAttribute('aria-checked', 'true');
    const note = document.createElement('span');
    Object.assign(note, { className: 'fh-buy__for', textContent: 'off the list' });
    tick.querySelector('.fh-buy__text').append(note);
    return left;
  }

  function newList() {
    const list = document.createElement('ul');
    list.className = 'fh-buys';
    list.setAttribute('role', 'list');
    return list;
  }

  // Writes these lines into a section, in place of its lists: one after each heading.
  function setLines(section, lines) {
    const old = [...section.querySelectorAll('.fh-aisle, .fh-buys')];
    const here = document.createComment('');
    (old[0] ?? section.querySelector(':scope > p')).before(here);
    let list = null;
    lines.forEach((line, i) => {
      if (isAisle(line)) {
        // Nothing is left in that aisle.
        if (i + 1 < lines.length && !isAisle(lines[i + 1])) here.before(line);
        else line.remove();
        list = null;
        return;
      }
      if (!list) {
        list = newList();
        if (isAisle(lines[i - 1])) list.setAttribute('aria-labelledby', lines[i - 1].id);
        here.before(list);
      }
      list.append(line);
    });
    old.filter((one) => !lines.includes(one)).forEach((one) => one.remove());
    here.remove();
  }

  // Puts the rows of the next render where they stand on the page now.
  function keepRows(next) {
    const before = Object.fromEntries(['to-buy', 'in-basket', 'shopping'].map((id) => [id, linesOf(live().querySelector(`#${id}`))]));
    const given = new Map(linesOf(next).map((row) => [keyOf(row), row]));
    const order = Object.fromEntries(Object.keys(before).map((id) => [id, linesOf(next.querySelector(`#${id}`))]));
    const here = new Set(Object.values(before).flat().map(keyOf));
    for (const [id, old] of Object.entries(before)) {
      if (!old.length) continue;
      const rows = [];
      for (const row of old) {
        const now = given.get(keyOf(row));
        if (now) rows.push(now);
        else if (isAisle(row)) rows.push(row.cloneNode(true));
        // The hub shows the first open things only: what is not among them may be there still.
        else if (id === 'shopping') { if (!own || isTicked(row)) rows.push(row.cloneNode(true)); }
        else if (!own) rows.push(gone(row));
      }
      order[id].forEach((row, i) => {
        if (here.has(keyOf(row)) || (isAisle(row) && !own)) return;
        if (id === 'to-buy' && !isAisle(row)) row.classList.add('fh-buy--new');
        if (!own && rows.some(isAisle) && !rows.some((one) => one.id === 'aisle-new')) {
          // At the end, and that is another aisle.
          rows.push(Object.assign(document.createElement('h3'), { className: 'fh-aisle', id: 'aisle-new', textContent: 'Just added' }));
        }
        const ahead = own ? order[id].slice(0, i).reverse().find((one) => rows.includes(one)) : rows.at(-1);
        rows.splice(rows.indexOf(ahead) + 1, 0, row);
      });
      let section = next.querySelector(`#${id}`);
      if (!section && rows.length && id === 'in-basket') {
        // The last thing in the basket was unticked.
        section = live().querySelector('#in-basket').cloneNode(true);
        section.querySelector('.fh-shop__clear')?.remove();
        section.querySelector('h2').textContent = 'In the basket';
        next.querySelector('#to-buy').after(section);
      }
      if (!section || !rows.length) continue;
      setLines(section, rows);
    }
    next.querySelectorAll('.fh-buys:empty').forEach((list) => list.remove());
    const above = rowsOf(next.querySelector('#to-buy')).filter((row) => isTicked(row) && given.has(row.dataset.key)).length;
    const title = next.querySelector('#in-basket h2');
    if (above && title) {
      const note = document.createElement('p');
      Object.assign(note, { className: 'fh-muted', textContent: `${above} ticked just now ${above === 1 ? 'is' : 'are'} still in the list above.` });
      title.after(note);
    }
    // What stands above the rows does not push them, either.
    const dinners = live().querySelector('.fh-shop__dinner');
    if (dinners && !own) next.querySelector('.fh-shop__dinner')?.replaceWith(dinners.cloneNode(true));
  }

  // The first row in sight that is still to buy: it stays at its height on the screen.
  const inSight = () => rowsOf(live()).map((row) => ({ key: row.dataset.key, top: row.getBoundingClientRect().top, row }))
    .find(({ top, row }) => top > 0 && top < innerHeight && !isTicked(row));

  // An idea keeps its place while she taps one after the other: where the one was that she took
  // stands the next, and the others do not move up under her finger.
  function keepIdeas(next) {
    const of = (page) => [...page.querySelectorAll('[data-fh-ideas] > .fh-btn')];
    const dish = (button) => button.firstChild.textContent.trim();
    const [old, now] = [of(live()), of(next)];
    if (old.length !== now.length || !old.length) return;
    const rest = now.filter((button) => !old.some((one) => dish(one) === dish(button)));
    const slots = old.map((one) => now.find((button) => dish(button) === dish(one)) ?? rest.shift());
    if (slots.includes(undefined) || new Set(slots).size !== now.length) return;
    const ids = now.map(({ id }) => id);
    slots.forEach((button, i) => {
      button.id = ids[i];
      (i ? slots[i - 1] : button.parentElement.querySelector('p')).after(button);
    });
  }

  // `from` is the panel the change came from: that one closes with the new render.
  async function refresh({ quiet = false, from = null } = {}) {
    const mine = ++turn;
    const response = await fetch(location.href, { headers: { Accept: 'text/html' } });
    const next = new DOMParser().parseFromString(await response.text(), 'text/html').getElementById('fh-live');
    await released;
    if (mine !== turn || (quiet && (!response.ok || occupied()))) return;
    // While the page was fetched she has opened another panel, and may be typing in it.
    const panel = !quiet && live().querySelector('.fh-pop[open]');
    if (panel && panel !== from) {
      clearTimeout(settle);
      settle = setTimeout(redraw, 400);
      return;
    }
    if (!next) {
      location.reload();
      return;
    }
    const html = next.outerHTML;
    const keeps = !settled && inUse() && rowsOf(live()).length > 0;
    drawnAt = Date.now();
    // A new number alone is nothing to see.
    const watch = live().querySelector('[data-fh-version]');
    if (watch) watch.dataset.fhVersion = next.querySelector('[data-fh-version]')?.dataset.fhVersion ?? '';
    if (quiet && seen(html) === seen(shown) && (keeps || !parked)) return;
    shown = html;
    const at = place();
    const open = [...live().querySelectorAll('details[id][open]:not(.fh-pop)')].map((d) => d.id);
    // The address may still say which form she came for: once saved, it stays closed.
    const shut = [...live().querySelectorAll('.fh-reveal[id]:not([open])')].map((d) => d.id);
    // What she changed in another form of the page, and only that: the rest of the
    // form shows what the server has now.
    const typed = [...live().querySelectorAll('form[id]')].filter((f) => f.dataset.dirty)
      .flatMap((f) => [...f.elements].filter(changed).map((e) => ({
        at: address(f, e), value: e.value, checked: e.checked, was: (f.dataset.fhAutosave !== undefined || f.dataset.fhGuard !== undefined) && e.defaultValue,
      })));
    const chosen = [...live().querySelectorAll('form[data-dirty] [data-fh-photos]')].filter((e) => e.files.length);
    const picked = [...live().querySelectorAll('form[data-dirty] [data-picked]')].map((e) => e.id);
    const anchor = !own && inSight();
    // The dinners stay under her thumb when the week above them grows by one.
    const held = own && at && document.activeElement.closest('#dinners') ? document.activeElement : null;
    const top = held?.getBoundingClientRect().top;
    if (keeps) keepRows(next);
    parked = keeps;
    own = false;
    settled = false;
    // Before it is drawn: opened after that, a long form would push away the days under it.
    for (const id of open) {
      const one = next.querySelector(`#${CSS.escape(id)}`);
      one?.setAttribute('open', '');
      // It was open before, so nothing has to be brought into view for it.
      one?.setAttribute('data-fh-kept', '');
    }
    for (const id of shut) next.querySelector(`#${CSS.escape(id)}`)?.removeAttribute('open');
    keepIdeas(next);
    drawing = true;
    live().replaceWith(document.importNode(next, true));
    drawing = false;
    const moved = anchor && rowsOf(live()).find((row) => row.dataset.key === anchor.key);
    if (moved) scrollBy({ top: moved.getBoundingClientRect().top - anchor.top, behavior: 'instant' });
    for (const { at, value, checked, was } of typed) {
      const el = root.querySelector(at);
      if (!el) continue;
      if (el.matches('[type=checkbox], [type=radio]')) el.checked = checked;
      if (!el.matches('[type=radio]')) el.value = value;
      // She never saw what somebody else has put there meanwhile: the server tells her.
      if (was !== false) el.defaultValue = was;
      el.closest('form').dataset.dirty = '1';
    }
    for (const { id, files } of chosen) {
      const el = document.getElementById(id);
      if (el) {
        setPhotos(el, [...files]);
        el.closest('form').dataset.dirty = '1';
      }
    }
    for (const id of picked) document.getElementById(id)?.setAttribute('data-picked', '1');
    queue.forEach((job) => job.show?.());
    restorePlace(at);
    const again = held?.id ? document.getElementById(held.id) : null;
    if (again?.closest('#dinners') && again.offsetHeight) scrollBy({ top: again.getBoundingClientRect().top - top, behavior: 'instant' });
    document.dispatchEvent(new CustomEvent('fh:refreshed'));
  }

  // Known to the server, so that a change sent again after a lost answer counts once.
  const ticket = () => `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;

  // A form as it is on the page now: it may have been drawn again while it waited.
  const now = (form) => (form.id && document.getElementById(form.id)) || form;

  let busy = false;
  let before = Promise.resolve();
  // One change after the other, and a double tap is one tap. `explain`
  // may add to what a failure says; `again` is an undo that is offered again when it fails.
  // `op` may be a function, asked when its turn comes; nothing happens when it has none.
  // `more` may add to what is offered next: it gets the answer, or nothing when it was refused.
  // Returns whether it was saved, or null for a dinner that waits for the line.
  async function act(op, source, explain = (message) => message, again = null, more = (answer) => answer?.offer) {
    if (source?.classList.contains('fh-busy')) return false;
    source?.classList.add('fh-busy');
    let finished;
    const mine = before;
    before = new Promise((resolve) => { finished = resolve; });
    await mine;
    busy = true;
    let dinner = null;
    try {
      let answer;
      let what;
      try {
        what = typeof op === 'function' ? await op() : op;
        if (!what) return false;
        if (what.op === 'dinners') {
          dinner = { op: { ...what, once: ticket() } };
          what = dinner.op;
          keep(dinner, { op: what, at: Date.now() });
          // Behind one that has not arrived nothing goes ahead.
          if (queue.some((job) => job.op.op === 'dinners')) return waits(dinner, source);
        }
        answer = await post(what);
        if (dinner) drop(dinner);
      } catch (error) {
        if (dinner && error.lost) return waits(dinner, source);
        if (dinner) drop(dinner);
        // The page was out of date: it is brought up to date for her, and the message says so.
        // What she has typed in a form of the page stays, but not in the small panel of an entry, which closes.
        const old = error.message.includes('Reload the page.');
        if (old && source?.matches('.fh-pop form')) delete now(source).dataset.dirty;
        const fresh = old && await refresh({ from: source?.closest('.fh-pop') }).then(() => true, () => false);
        if (fresh) error.message = error.message.replace('Reload the page.', 'The page is up to date now.');
        say(explain(error.message, error), { bad: true, undoOp: again, offered: error.offer ?? more(), url: error.url });
        // To what has to be put right, which may be a screen above the button.
        const wrong = error.field && now(source)?.elements?.[error.field];
        if (wrong) {
          // The hub goes there, not she: what is wrong stays to be read.
          correcting = true;
          wrong.focus({ preventScroll: true });
          correcting = false;
          wrong.scrollIntoView({ block: 'center' });
        }
        return false;
      }
      if (answer.goto_url) {
        // The ingredients of this very week: only opened. The message has led there, and would lie over their button.
        const near = nearest(answer.goto_url);
        if (near === '#week-shop') {
          toast.hidden = true;
          history.replaceState(null, '', near);
          openHash();
          document.getElementById('week-shop-open').focus({ preventScroll: true });
        } else location.assign(answer.goto_url);
        return true;
      }
      if (source?.matches('form')) delete now(source).dataset.dirty;
      if (source?.dataset?.fhCloses !== undefined) {
        const fold = now(source).closest('details');
        fold.open = false;
        fold.querySelector('summary').focus({ preventScroll: true });
      }
      // She came for one event, and that is written down: from here on it is the page as ever.
      const came = source?.dataset?.fhThen;
      if (came) history.replaceState(null, '', came);
      settled = ['shop_clear', 'shop_order'].includes(what.op);
      // It is saved from here on, whatever becomes of the page.
      own = true;
      const said = sayings;
      const asked = Boolean(source?.closest('.fh-question'));
      const stale = await refresh({ from: source?.closest('.fh-pop') }).then(() => '', () => ' This page could not be brought up to date: reload it.');
      if (asked) holdQuestion();
      // She sees what it has become, marked as by a link to it, and the way back is at hand.
      const back = came && document.getElementById(`note-${answer.memory}`) && document.querySelector('#way-back a');
      if (back) {
        location.replace(`#note-${answer.memory}`);
        showCard(answer.memory);
      }
      // A line that was added while the page was drawn has the newer message.
      // What was undone offers no Undo again, also where the answer has one (a dinner).
      if (said === sayings || stale) say((answer.message ?? 'Saved.') + stale, { undoOp: again ? null : answer.undo, offered: more(answer), url: back ? back.href : answer.url, urlText: back ? back.textContent : answer.url_text, what: typeof what.text === 'string' && what.text || undefined });
      return true;
    } finally {
      busy = false;
      finished();
      source?.classList.remove('fh-busy');
    }
  }

  // ---- Ticks and list lines: shown at once, sent one after the other ---------
  // For somebody who ticks faster than the shop's reception answers. A job is
  // { op, show, failed, brief }: show() puts its effect on the page (again after a
  // render), failed(error) takes it back, and may return what to say about it.
  const queue = [];
  let sending = false;
  let settle = 0;

  // Each waits on the device as well, until the server has answered: the phone may close
  // the page before the line is back. For the account that made it, and no other.
  const WAITING = `family-hub-op:${script.dataset.user ?? 0}:`;
  const waiting = () => Object.keys(localStorage).filter((key) => key.startsWith(WAITING)).sort();
  function keep(job, changes) {
    job.kept = { ...job.kept, ...changes };
    const text = JSON.stringify(job.kept);
    try {
      const key = WAITING + job.op.once;
      if (text.length > 20000 || (localStorage.getItem(key) === null && waiting().length >= 100)) throw new Error('too much');
      localStorage.setItem(key, text);
    } catch { job.kept = null; }
  }
  function drop(job) {
    try { localStorage.removeItem(WAITING + job.op.once); } catch { /* a browser that keeps nothing */ }
  }

  // A dinner that did not arrive waits like a tick does. Its field shows it, and says so.
  function waits(job, source) {
    if (source?.matches('form')) delete now(source).dataset.dirty;
    send(job);
    return null;
  }
  function dinnerFields({ op }) {
    const out = [];
    for (const form of live().querySelectorAll('[data-fh-form="dinners"]')) {
      const week = form.elements.week?.value ?? JSON.parse(form.dataset.fhArgs ?? '{}').week;
      for (const el of week === op.week ? form.elements : []) if (el.type === 'text' && op[el.name] !== undefined) out.push(el);
    }
    return out;
  }
  function markDinner(job) {
    for (const el of dinnerFields(job)) {
      // What she has typed since stays.
      if (!changed(el)) el.value = job.op[el.name];
      el.defaultValue = job.op[el.name];
      const id = `${el.id}-waits`;
      if (document.getElementById(id)) continue;
      const note = document.createElement('span');
      Object.assign(note, { id, className: 'fh-waits', textContent: 'not sent yet' });
      el.after(note);
      el.setAttribute('aria-describedby', id);
    }
  }
  function unmarkDinner(job) {
    const still = queue.filter((other) => other.op.op === 'dinners').flatMap(dinnerFields);
    for (const el of dinnerFields(job).filter((field) => !still.includes(field))) {
      document.getElementById(`${el.id}-waits`)?.remove();
      el.removeAttribute('aria-describedby');
    }
  }

  // "Tomorrow", sent two days later, is counted from the day she wrote it.
  function aged({ op, kept }) {
    const ago = kept ? Math.round((new Date(localDay(new Date())) - new Date(localDay(new Date(kept.at)))) / 864e5) : 0;
    return ago > 0 ? { ...op, days_ago: ago } : op;
  }

  // Things for the list that the server does not have yet stand on top of it, for whoever
  // is on the page of that list. Without a tick box that works: there is nothing to tick yet.
  const waitingRows = (job) => [...live().querySelectorAll(`[data-waits="${job.op.once}"]`)];
  function showWaiting(job) {
    const { op } = job;
    const form = op.op === 'shop_add' && [...root.querySelectorAll('[data-fh-form="shop_add"]')].find((one) => (one.elements.list?.value ?? '') === String(op.list ?? ''));
    const section = form && live().querySelector('#to-buy, #shopping');
    if (!section || waitingRows(job).length) return;
    // A comma in "1,5 l" separates nothing, nor does one in brackets.
    const names = op.items ?? (op.text ?? '').replace(/\([^()]*\)/g, (more) => more.replace(/,/g, '\u0001').replace(/;/g, '\u0002'))
      .replace(/(\d),(\d)/g, '$1\u0001$2').split(/[,;]/).map((name) => name.replace(/\u0001/g, ',').replace(/\u0002/g, ';').trim()).filter(Boolean);
    // Above the aisles: nobody knows yet where they belong.
    const aisle = section.querySelector('.fh-aisle');
    let list = section.querySelector('.fh-buys');
    if (aisle && !aisle.previousElementSibling?.matches('.fh-buys')) {
      list = newList();
      aisle.before(list);
    } else if (!list) {
      list = newList();
      // Instead of "Nothing to buy".
      section.querySelector(':scope > p')?.replaceWith(list);
    }
    list.prepend(...names.map((name) => {
      const row = document.createElement('li');
      row.className = 'fh-buy fh-buy--waits';
      row.dataset.waits = op.once;
      row.innerHTML = '<span class="fh-buy__tick"><span class="fh-buy__box" aria-hidden="true"></span><span class="fh-buy__text">'
        + '<span class="fh-buy__label"></span><span class="fh-buy__for">not sent yet</span></span></span>';
      row.querySelector('.fh-buy__label').textContent = name;
      return row;
    }));
    countBy(section, names.length);
  }

  // The number in the heading of a list, until the next render has it from the server.
  function countBy(section, more) {
    const title = section?.querySelector('h2');
    if (!title) return;
    const count = Number(title.textContent.match(/\((\d+)\)$/)?.[1] ?? 0) + more;
    title.textContent = title.textContent.replace(/ \(\d+\)$/, '') + (count > 0 ? ` (${count})` : '');
  }

  // Not under a panel she has just opened.
  function redraw() {
    if (live().querySelector('.fh-pop[open]')) {
      settle = setTimeout(redraw, 400);
      return;
    }
    settle = 0;
    refresh().catch(() => {});
  }

  async function send(job) {
    if (!job.kept) {
      job.op = { ...job.op, once: job.op.once ?? ticket() };
      keep(job, { op: job.op, at: Date.now() });
    }
    // On a good line it is in its place before anybody would read "not sent yet".
    const written = Date.now();
    const dinner = job.op.op === 'dinners';
    const draw = dinner ? () => markDinner(job) : job.show;
    if (dinner) draw();
    job.show = () => {
      draw?.();
      if (job.kept?.lost || Date.now() - written >= 600) showWaiting(job);
    };
    if (job.kept?.lost) showWaiting(job);
    setTimeout(() => { if (queue.includes(job)) showWaiting(job); }, 600);
    queue.push(job);
    turn++; // A render that started before this tap would show the old state.
    clearTimeout(settle);
    if (sending) return;
    sending = true;
    let pause = 0;
    while (queue.length) {
      const next = queue[0];
      try {
        const answer = await post(aged(next));
        drop(next);
        queue.shift();
        // What was sent long after she wrote it does not push the rows away, either.
        own ||= !next.brief && !next.kept?.lost;
        if (next.op.op === 'dinners') unmarkDinner(next);
        waitingRows(next).forEach((row) => row.querySelector('.fh-buy__for').remove());
        if (next.again) last = { undo: answer.undo, again: next.again };
        if (next.earlier) next.earlier(answer);
        else say(answer.message ?? 'Saved.', { undoOp: answer.undo, offered: answer.offer, url: answer.url, brief: next.brief, what: typeof next.op.text === 'string' && next.op.text || undefined });
      } catch (error) {
        if (error.lost) {
          if (next.kept && !next.kept.lost) keep(next, { lost: true });
          queue.forEach((one) => showWaiting(one));
          say(`No connection. ${queue.every((one) => one.kept) ? 'This is kept on this device, and sent as soon as it is back.'
            : 'This is kept, and sent as soon as it is back. Leave the page open.'}`, { bad: true });
          await new Promise((resolve) => { setTimeout(resolve, 3000); });
          continue;
        }
        queue.shift();
        if (error.away && next.kept) {
          keep(next, { lost: true });
          say('You are signed out. This is kept on this device, and sent when you open the hub again.', { bad: true });
          continue;
        }
        drop(next);
        waitingRows(next).forEach((row) => row.remove());
        if (next.op.op === 'dinners') unmarkDinner(next);
        if (next.earlier) next.earlier(null, error);
        else say(next.failed?.(error) ?? error.message.replace('Reload the page.', 'The page is up to date now.'), { bad: true });
      }
      pause = Math.max(pause, next.pause ?? 0);
    }
    sending = false;
    // Not for each tick of somebody who goes on ticking.
    settle = setTimeout(redraw, pause);
  }
  addEventListener('beforeunload', (event) => { if (queue.some((job) => !job.kept)) event.preventDefault(); });

  // What an earlier page could not send. Told together, and only when she had to leave
  // it behind: what was on its way when she went to the next page has arrived.
  function sendEarlier() {
    let jobs = [];
    try {
      jobs = waiting().map((key) => JSON.parse(localStorage.getItem(key)))
        .map((kept) => ({ op: kept.op, kept, late: kept.lost || Date.now() - kept.at > 15000 }));
      // Behind one that did not arrive, nothing else did.
      jobs.forEach((job, i) => { job.late ||= jobs[i - 1]?.late; });
    } catch { /* a browser that keeps nothing */ }
    let left = jobs.length;
    const sent = [];
    const refused = [];
    for (const job of jobs) {
      job.earlier = (answer, error) => {
        left--;
        if (answer && job.late) sent.push(answer);
        // A line that was refused goes back into the box, with what she had set.
        if (error && job.op.op === 'capture' && job.op.text) capture?.putBack({ line: job.op.text, hand: { ...job.op, touched: job.op.touched ?? '' } });
        if (error) refused.push(`${job.op.text ? `“${job.op.text}”: ` : ''}${error.message}`);
        if (left || (!sent.length && !refused.length)) return;
        const one = sent.length === 1 && !refused.length && sent[0];
        const told = [];
        if (one) told.push(`1 change from earlier was sent. ${one.message ?? ''}`);
        else if (sent.length) told.push(`${sent.length} change${sent.length === 1 ? '' : 's'} from earlier ${sent.length === 1 ? 'was' : 'were'} sent.`);
        if (refused.length) told.push(`Not saved from earlier: ${refused.join(' ')}`);
        say(told.join(' '), { bad: refused.length > 0, stay: true, undoOp: one?.undo, offered: one?.offer, url: one?.url });
      };
      send(job);
    }
  }

  let tapped = { key: '', at: 0 };
  function setSwitch(button) {
    const key = button.dataset.fhSet;
    // A double tap is one tap.
    if (tapped.key === key && Date.now() - tapped.at < 400) return;
    tapped = { key, at: Date.now() };
    const checked = button.getAttribute('aria-checked') !== 'true';
    const show = (value) => root.querySelectorAll('[data-fh-set]').forEach((el) => {
      if (el.dataset.fhSet !== key || el.getAttribute('aria-checked') === String(value)) return;
      el.setAttribute('aria-checked', String(value));
      countBy(live().querySelector('#to-buy, #shopping'), value ? -1 : 1);
    });
    show(checked);
    send({ op: { ...JSON.parse(key), checked }, show: () => show(checked), failed: () => show(!checked), pause: 1200, brief: true });
  }

  function queueButton(button) {
    if (button.getAttribute('aria-disabled') === 'true') return;
    const key = button.dataset.fhDo;
    const show = (off) => root.querySelectorAll('[data-fh-queue]').forEach((el) => {
      if (el.dataset.fhDo !== key) return;
      el.setAttribute('aria-disabled', String(off));
      if (el.matches('.fh-tick')) el.closest('li')?.classList.toggle('fh-item--done', off);
    });
    show(true);
    send({ op: JSON.parse(key), show: () => show(true), failed: () => show(false), pause: 1200 });
  }

  function queueForm(form) {
    const op = formOp(form);
    const input = form.querySelector('input:not([type=hidden])');
    input.value = '';
    delete form.dataset.dirty;
    input.focus();
    send({ op, failed: () => {
      const now = document.getElementById(input.id);
      if (now && !now.value) now.value = op[input.name];
    } });
  }

  // A list copied from a message has a line for each thing, and a field of one line would
  // run them together.
  root.addEventListener('paste', (event) => {
    const field = event.target;
    const text = event.clipboardData?.getData('text/plain') ?? '';
    if (!field.matches('[data-fh-form="shop_add"] input') || !/[\r\n]/.test(text.trim())) return;
    event.preventDefault();
    const lines = text.split(/[\r\n]+/).map((line) => line.replace(/^\s*(?:[-*•–]\s*)?(?:\[[ xX]?\]\s*)?(?:\d+[.)]\s+)?/, '').trim()).filter(Boolean);
    field.setRangeText(lines.join(', '), field.selectionStart, field.selectionEnd, 'end');
    field.dispatchEvent(new Event('input', { bubbles: true }));
  });

  // Two people in two aisles, or a tablet in the kitchen that nobody reloads: look at
  // the server's page every so many seconds, and when the phone comes out of the pocket.
  let looked = Date.now();
  async function look(event) {
    const every = Number(live().querySelector('[data-fh-watch]')?.dataset.fhWatch || 15) * 1000;
    if (document.hidden || busy || queue.length || settle) return;
    if (parked && !inUse()) {
      if (!occupied()) refresh({ quiet: true }).catch(() => {});
      return;
    }
    if (!live().querySelector('[data-fh-watch]')) return;
    if (event?.type !== 'visibilitychange' && Date.now() - looked < every - 1000) return;
    if (occupied()) return;
    looked = Date.now();
    // The week costs more to draw than to ask whether anything has changed in the hub. What
    // was changed on an ordinary page of mahresources shows after five minutes.
    const { fhVersion } = live().querySelector('[data-fh-watch]').dataset;
    if (fhVersion && event?.type !== 'visibilitychange' && Date.now() - drawnAt < 300000) {
      const answer = await fetch(`${api}/version`).then((response) => response.json()).catch(() => null);
      if (!answer || answer.version === fhVersion || busy || queue.length || settle || occupied()) return;
    }
    refresh({ quiet: true }).catch(() => {});
  }
  setInterval(look, 5000);
  // The server has no clock of this place: what is over by now is told here.
  const fade = () => {
    const at = new Date();
    const now = `${String(at.getHours()).padStart(2, '0')}:${String(at.getMinutes()).padStart(2, '0')}`;
    for (const row of root.querySelectorAll('[data-over]')) {
      if (row.dataset.over > now || row.classList.contains('fh-item--over')) continue;
      row.classList.add('fh-item--over');
      row.querySelector('.fh-clock')?.insertAdjacentHTML('afterend', '<span class="fh-over">over</span> ');
    }
  };
  fade();
  setInterval(fade, 30000);
  document.addEventListener('fh:refreshed', fade);
  document.addEventListener('visibilitychange', (event) => {
    // Put away, the rows may move; taken out again, they are looked at from the first moment.
    touched = document.hidden ? 0 : Date.now();
    if (!document.hidden) look(event);
    else if (parked && !busy && !queue.length && !settle) refresh({ quiet: true }).catch(() => {});
  });

  // What she wrote in the memories form that was saved last, for its undo.
  let last = null;
  // While that is filled in again.
  let filling = false;

  // A form's named fields as an op. A name ending in [] collects a list.
  function formOp(form) {
    const op = { ...JSON.parse(form.dataset.fhArgs ?? '{}'), op: form.dataset.fhForm };
    for (const [name, value] of new FormData(form)) {
      if (value instanceof File) continue;
      const el = form.elements[name];
      if (el instanceof Element && el.dataset.fhAuto !== undefined && !el.dataset.picked) continue;
      if (name.endsWith('[]')) (op[name.slice(0, -2)] ??= []).push(value);
      else op[name] = value;
    }
    if (form.dataset.fhPartial !== undefined) {
      const kept = new Set([...form.elements].filter(changed).map((el) => el.name));
      // What stood there before goes along, so that nothing newer is overwritten unseen.
      for (const name of form.dataset.fhGuard === undefined ? [] : kept) {
        const all = [...form.elements].filter((el) => el.name === name);
        op[`was_${name.replace('[]', '')}`] = name.endsWith('[]') ? all.filter((el) => el.defaultChecked).map((el) => el.value) : all[0].defaultValue;
      }
      for (const { name, type } of [...form.elements].filter((el) => el.name && el.type !== 'file' && el.dataset.fhKeep === undefined)) {
        const key = name.replace('[]', '');
        if (!kept.has(name)) delete op[key];
        // Nobody ticked any more is a change too.
        else if (key !== name) op[key] ??= [];
        else if (type === 'checkbox') op[key] ??= '';
      }
    }
    return op;
  }

  // The day and time where she is. The server may be somewhere else.
  const clockNow = () => `${localDay(new Date())} ${new Date().toTimeString().slice(0, 5)}`;

  // `by` is the button pressed: one with a name says something too ("Every time").
  async function submit(form, by) {
    let sent = 0;
    let fresh = [];
    let draft = null;
    let line = null;
    let field = null;
    let refused = false;
    const done = await act(async () => {
      await form.sync?.();
      line = form.taken?.();
      const leftOut = [];
      for (const input of photosOf(now(form))) {
        const out = await sift(input);
        keepFilms(input, out.filter(isFilm));
        refused ||= out.some(isFilm);
        leftOut.push(...out.filter((file) => !isFilm(file)).map((file) => file.name));
      }
      // Only now is it known which fields count.
      const latest = now(form);
      if (form.id === 'memory-form') draft = { ...drafted(latest), files: [...latest.querySelector('[data-fh-photos]').files] };
      const chosen = photosOf(latest).flatMap((input) => [...input.files]);
      const op = formOp(latest);
      if (by?.name) op[by.name] = by.value;
      if (op.op === 'capture') op.clock = clockNow();
      // The shopping list and a dinner keep no photo, as the preview said.
      const files = keepsPhotos(latest) ? chosen : [];
      if (chosen.length) op.photos = chosen.length;
      if (files.length) {
        op.photo_days = await daysOf(files);
        const { ids, taken } = await uploadAll(files, { owner: op.person_ids?.[0] ?? op.person_id });
        fresh = ids.filter((id) => uploaded.has(id));
        Object.assign(op, { resource_ids: ids, taken, fresh });
        sent = files.length;
      }
      if (leftOut.length) op.left_out = leftOut;
      // Also where the field is out of sight, as in the capture box.
      field = latest.querySelector('[data-fh-photos]');
      if (field && filmsOf(field).ids.length) op.videos = filmsOf(field).ids;
      if (op.op === 'album_add' && !op.leave) {
        if (op.ids) say('Reading the days of the pictures…', { stay: true });
        op.found = await libraryDays([...latest.querySelectorAll('[data-fh-file]:checked')].map((box) => JSON.parse(box.dataset.fhFile)));
      }
      return op;
    }, form, (message, { none }) => {
      if (!sent || none) return message;
      return `${message} ${sent === 1 ? 'The photo is' : 'The photos are'} in the library already and will not be added twice.`;
    }, null, (answer) => {
      // A video that came along has a way to its memory now. One from before has no part in what
      // went wrong since.
      const film = field && (answer || refused) && filmOffer(field, answer?.memory);
      const next = answer?.offer?.choices ?? (answer?.offer ? [answer.offer] : []);
      if (!film) return answer?.offer;
      return next.length ? { choices: [...next, film] } : film;
    });
    const kept = field && films.get(field.id);
    if (done && field) films.delete(field.id);
    if (done) fresh.forEach((id) => uploaded.delete(id));
    if (done && form.id === 'memory-form') {
      last = { undo, draft, films: kept };
      dropDraft();
      openCompose(false);
    }
    if (done && form.matches('[data-fh-draft]')) dropForm(form);
    if (done && form.dataset.fhForm === 'memory_edit') showCard(JSON.parse(form.dataset.fhArgs).id);
    if (done && form.isConnected) {
      form.reset();
      form.dispatchEvent(new CustomEvent('fh:saved'));
      if (line) last = { undo, again: () => form.putBack(line) };
    }
    return done;
  }

  // The memory she has just changed is where she looks, also when it stands elsewhere now. One
  // that is on another page of the album has its link in the message.
  function showCard(id) {
    const card = document.getElementById(`note-${id}`);
    if (!card) return;
    card.focus({ preventScroll: true });
    // Once the cards have found their places.
    requestAnimationFrame(() => requestAnimationFrame(() => {
      const { top, bottom } = card.getBoundingClientRect();
      if (top < 72 || bottom > innerHeight) card.scrollIntoView();
    }));
  }

  // ---- Fields that save themselves -------------------------------------------
  // Each on its own, so that a day somebody else has planned meanwhile is left alone.
  async function saveField({ id }) {
    let field = null;
    let was = '';
    const done = await act(() => {
      const el = document.getElementById(id);
      // Leaving a field is told twice, and the second time there is nothing left to save.
      if (!el || !changed(el)) return null;
      field = el;
      was = field.defaultValue;
      // From here on it is the server's: what she types next is a change again.
      field.defaultValue = field.value;
      const { fhArgs = '{}', fhForm } = field.form.dataset;
      return { ...JSON.parse(fhArgs), op: fhForm, [field.name]: field.value, [`was_${field.name}`]: was };
    });
    if (done !== false || !field) return;
    field.defaultValue = was;
    field.form.dataset.dirty = '1';
  }
  const savesItself = (el) => el?.matches?.('[data-fh-autosave] input') && changed(el);
  for (const name of ['change', 'focusout']) {
    root.addEventListener(name, (event) => {
      // Not when the field goes because the page is drawn, nor when she looks into another window.
      if (drawing || (name === 'focusout' && document.activeElement === event.target)) return;
      if (savesItself(event.target)) saveField(event.target);
    });
  }
  // Leaving the page with the cursor still in the field.
  for (const name of ['beforeunload', 'pagehide']) {
    addEventListener(name, () => { if (savesItself(document.activeElement)) saveField(document.activeElement); });
  }

  root.addEventListener('click', (event) => {
    const fill = event.target.closest('[data-fh-fill]');
    if (fill) {
      const field = document.getElementById(fill.dataset.fhFill);
      field.value = fill.textContent;
      if (fill.dataset.fhMany) field.form.elements.servings.value = fill.dataset.fhMany;
      field.dispatchEvent(new Event('input', { bubbles: true }));
      // On to the first thing that is still to be written.
      ([...field.form.elements].find((el) => (el.required || el.matches('textarea')) && !el.value) ?? field).focus();
    }
    const toggle = event.target.closest('[data-fh-set]');
    if (toggle) setSwitch(toggle);
    const button = event.target.closest('[data-fh-do]');
    if (button?.dataset.fhQueue !== undefined) queueButton(button);
    else if (button) act(JSON.parse(button.dataset.fhDo), button);
  });

  root.addEventListener('submit', (event) => {
    if (!event.target.dataset.fhForm) return;
    event.preventDefault();
    if (event.target.later?.()) return;
    if (event.target.dataset.fhAutosave !== undefined) {
      const field = document.activeElement;
      if (savesItself(field)) saveField(field);
      // Return goes on to the next day, as Tab does. On a phone it puts the keyboard away.
      if (field.matches('#plan-form input') && matchMedia('(hover: hover) and (pointer: fine)').matches) {
        const days = [...field.form.querySelectorAll('.fh-plan__day input')];
        days[days.indexOf(field) + 1]?.focus();
      }
    } else if (event.target.dataset.fhQueue !== undefined) queueForm(event.target);
    else submit(event.target, event.submitter);
  });

  root.addEventListener('input', (event) => {
    const form = event.target.closest('#fh-live form');
    if (form) form.dataset.dirty = '1';
    if (form) typedAt = Date.now();
    // She is putting right what the message is about, or is on to the next memory, and
    // needs what lies under it.
    const next = (form?.id === 'memory-form' || event.target.type === 'file') && !filling && !busy;
    if ((next || toast.classList.contains('fh-toast--bad')) && !queue.length) toast.hidden = true;
  });

  // "All 7 with nobody yet, meanwhile: Helga" chooses her in each line that is not ticked; one of them can be changed again.
  root.addEventListener('change', ({ target }) => {
    if (!target.closest('[data-fh-all]')) return;
    for (const one of target.form.querySelectorAll('select[name="meanwhile[]"]')) {
      const option = [...one.options].find((entry) => entry.value.endsWith(` ${target.value}`));
      // (What somebody does as usual is not one of them.)
      if (target.value && option && !one.value.endsWith(' self') && !one.closest('li').querySelector('[type=checkbox]').checked) one.value = option.value;
    }
  });
  root.addEventListener('change', (event) => {
    const el = event.target.closest('[data-fh-change]');
    if (!el) return;
    act({ ...JSON.parse(el.dataset.fhChange), value: el.type === 'checkbox' ? el.checked : el.value }, el);
  });

  // Pressed from the keyboard, a button of the message is gone with the message: on to what is
  // asked next, there or on the page. To the words and not to a button, which a second Enter would press.
  let byKey = false;
  toast.addEventListener('click', (event) => { byKey = !event.detail; }, true);
  function fromMessage() {
    if (!byKey || document.activeElement !== document.body) return;
    const next = choices.hidden && offerButton.hidden && document.getElementById('kin-question-text') || status;
    status.tabIndex = -1;
    next.focus({ preventScroll: true });
    if (next !== status) intoView(next);
  }
  undoButton.addEventListener('click', async () => {
    const taken = undo;
    if (!taken || !await act(taken, undoButton, undefined, taken)) return;
    fromMessage();
    if (last?.undo === taken) {
      if (last.draft) fillMemory(last.draft);
      if (last.films) films.set('memory-photos', last.films);
      last.again?.();
    }
  });
  // What an offer does: some are for the page, and the others are ops.
  function take(op, button) {
    if (op.photos) openPhotos(op.photos, op.photos.map(({ id }) => id));
    else if (op.days) readDays(true);
    else if (op.videos) sendVideos(op, button);
    else if (op.newer) takeNewer(op);
    else if (op.draft) {
      toast.hidden = true;
      fillMemory(op.draft);
      document.getElementById('memory-text').focus();
    }
    else if (op.ask) askFirst(op);
    else if (op.again) {
      say(op.again.message, op.again.options);
      (undo ? undoButton : document.getElementById('fh-toast-close')).focus();
    } else answerWith(op, button);
  }
  // Whose job it is, answered in the message of an entry that was just made: Undo takes the
  // name back, and the entry itself can still go.
  const isNew = (one) => one?.op === 'remove' || (one?.op === 'undo_all' && one.ops.every(({ op }) => op === 'remove'));
  async function answerWith(op, button) {
    const made = undo;
    const goes = isNew(made) && ['move', 'call_name'].includes(op.op);
    const more = (answer) => {
      if (!goes || !answer) return answer?.offer;
      const next = answer.offer?.choices ?? (answer.offer ? [answer.offer] : []);
      return { choices: [...next, { label: 'Remove the entry', op: made }] };
    };
    if (!await act(op, button, undefined, null, more)) return;
    fromMessage();
    if (last?.undo === op) last.again?.();
  }
  // What nothing brings back is asked first, in the same place and without the Undo beside it.
  // "Keep" leads back to the message before, and has the cursor. A second tap that comes too
  // soon to be an answer deletes nothing.
  function askFirst({ ask, ...op }) {
    say(ask, { stay: true, offered: { choices: [{ label: op.ids.length === 1 ? 'Keep it' : 'Keep them', op: { again: lastSaid } }, { label: 'Delete for good', op }] } });
    const [keep, sure] = choices.children;
    keep.focus();
    sure.disabled = true;
    setTimeout(() => { sure.disabled = false; }, 600);
  }
  offerButton.addEventListener('click', () => { if (offer) take(offer, offerButton); });

  // A memory or a recipe that somebody has changed since its form was opened (`newer`). `mine` sends what
  // she has typed over it, now that she knows; else the newer words come into the form, and
  // hers are one tap away.
  function takeNewer({ newer, mine, back }) {
    const form = document.getElementById(newer.form);
    if (!form) return;
    const own = { form: newer.form };
    const names = ['text', 'date', 'name', 'link', 'servings', 'prep_minutes', 'cook_minutes', 'ingredients', 'how'].filter((name) => newer[name] !== undefined);
    for (const name of names) {
      const field = form.elements[name];
      own[name] = field.value;
      // What the page shows as the stored one is the newer one from here on.
      const typed = field.value;
      if (!back) field.defaultValue = newer[name];
      field.value = mine ? typed : newer[name];
    }
    form.dataset.dirty = '1';
    // The tap on the message has closed the panel.
    setTimeout(() => {
      for (let fold = form.closest('details'); fold; fold = fold.parentElement.closest('details')) fold.open = true;
      if (!mine) form.elements[names[0]].focus();
    });
    if (mine) form.requestSubmit();
    else say(back ? 'Your own words are in the form again.' : 'This is the newer one. Yours was not saved.', { offered: back ? null : { label: 'Back to mine', op: { newer: own, back: true } }, stay: !back });
  }
  document.getElementById('fh-toast-close').addEventListener('click', () => {
    toast.hidden = true;
    undo = null;
  });

  // ---- A long list that shows only what has all the words typed above it -------
  root.addEventListener('input', ({ target }) => {
    if (!target.dataset.fhFind) return;
    const words = target.value.toLowerCase().split(/\s+/).filter(Boolean);
    let count = 0;
    // Several lists, one below the other: what is folded away is found as well.
    const lists = target.dataset.fhFind.split(' ').map((id) => document.getElementById(id)).filter(Boolean);
    for (const row of lists.flatMap((list) => [...list.children])) {
      // Not the words of a panel, which has everybody's name in it.
      const text = [...row.children].filter((part) => !part.querySelector('.fh-pop')).map((part) => part.textContent).join(' ').toLowerCase();
      row.hidden = !words.every((word) => text.includes(word));
      if (!row.hidden) count += 1;
    }
    // Of several, those with nothing in them make room.
    if (lists.length > 1) for (const list of lists) list.closest('section').hidden = [...list.children].every((row) => row.hidden);
    document.getElementById(`${target.id}-says`).textContent = !words.length ? '' : count ? `${count} found` : 'Nothing found';
  });

  // ---- Small panels: one open at a time, closed by Escape or a tap elsewhere --
  const pops = (except) => root.querySelectorAll('.fh-pop[open]').forEach((d) => d !== except && d.removeAttribute('open'));
  document.addEventListener('click', (event) => pops(event.target.closest('.fh-pop')));
  // The name is the largest thing on a row, so a tap on it opens what the dots open. With a
  // key held down, or from there, it is the page of the entry. So it is from the keyboard, where the dots are one Tab away.
  root.addEventListener('click', (event) => {
    const name = event.target.closest('[data-fh-opens]');
    const pop = name && document.getElementById(name.dataset.fhOpens);
    if (!pop || !event.detail || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    const open = pop.open;
    setTimeout(() => {
      pop.open = !open;
      if (!open) pop.querySelector('summary').focus({ preventScroll: true });
    });
  });
  // As much of a panel as fits under the header and the days of the week.
  const bring = (top, bottom) => {
    const over = bottom + 16 - innerHeight;
    if (over > 0) scrollBy({ top: Math.min(over, top - 72), behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  };
  // The fields of a round take the place of its other buttons, and of the one just pressed.
  root.addEventListener('toggle', ({ target }) => {
    if (!target.open || !target.matches('.fh-pop .fh-pause') && !target.matches('.fh-pop .fh-change')) return;
    const body = target.closest('.fh-pop__body').getBoundingClientRect();
    target.querySelector('input').focus({ preventScroll: true });
    bring(body.top, body.bottom);
  }, true);
  // "Stop or remove" at the end of a panel opens below the edge of a phone.
  root.addEventListener('toggle', ({ target }) => {
    if (!target.open || !target.matches('.fh-pop .fh-more, .fh-pop .fh-about')) return;
    target.lastElementChild.scrollIntoView({ block: 'nearest' });
    const { top, bottom } = target.getBoundingClientRect();
    bring(top, bottom);
  }, true);
  // Closed and opened again, a panel begins with its buttons, and not with the form she had open in it.
  root.addEventListener('toggle', ({ target }) => {
    if (!target.open && target.matches('.fh-pop')) target.querySelectorAll('details[open]').forEach((rest) => { rest.open = false; });
  }, true);
  // What opens below the edge of the screen is brought into view.
  root.addEventListener('toggle', (event) => {
    if (!event.target.open || !event.target.matches('.fh-pop, .fh-reveal')) return;
    if (event.target.dataset.fhKept !== undefined) {
      delete event.target.dataset.fhKept;
      return;
    }
    const box = event.target.getBoundingClientRect();
    const panel = event.target.lastElementChild;
    panel.style.translate = '';
    const body = panel.getBoundingClientRect();
    if (event.target.matches('.fh-pop')) {
      const width = document.documentElement.clientWidth;
      const aside = Math.min(0, width - 8 - body.right) || Math.max(0, 8 - body.left);
      if (aside) panel.style.translate = `${aside}px`;
    }
    // The dish as well, where that brings up no keyboard over the page.
    const dish = matchMedia('(hover: hover)').matches && panel.closest('.fh-week__dinner')?.querySelector('input[type=text]');
    (panel.querySelector('[data-fh-first]') ?? (dish || null))?.focus({ preventScroll: true });
    bring(Math.min(box.top, body.top), body.bottom);
  }, true);
  document.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape') return;
    const pop = root.querySelector('.fh-pop[open]');
    if (!pop) return;
    pops();
    // The one of a cell of the week stood far from its button, and the page stays there.
    pop.querySelector('summary').focus({ preventScroll: Boolean(pop.querySelector('.fh-pop__body').style.top) });
  });

  // ---- Pictures and words ----------------------------------------------------
  // A picture opens in the host's viewer, which pages through all of its album. A
  // click that asks for a new tab, or a page without the viewer, gets the file.
  root.addEventListener('click', (event) => {
    const link = event.target.closest('[data-lightbox-item]');
    const viewer = link && window.Alpine?.store('lightbox');
    if (!viewer || event.ctrlKey || event.metaKey || event.shiftKey) return;
    // The words of the photo are where the message is.
    hideToast();
    viewer.openFromClick({ currentTarget: link, preventDefault: () => event.preventDefault() },
      Number(link.dataset.resourceId), link.dataset.contentType);
  });

  // The day she looks at is marked in the strip of days.
  let looking = 0;
  function markDay() {
    looking = 0;
    const strip = live()?.querySelector('.fh-jump');
    if (!strip?.offsetHeight) return;
    const edge = strip.getBoundingClientRect().bottom + 60;
    const days = [...live().querySelectorAll('.fh-week__col')].filter((day) => day.offsetHeight);
    const here = days.filter((day) => day.getBoundingClientRect().top < edge).pop();
    strip.querySelectorAll('a').forEach((a) => a.classList.toggle('fh-jump--here', a.hash === `#${here?.id}`));
  }
  addEventListener('scroll', () => { looking ||= requestAnimationFrame(markDay); }, { passive: true });
  document.addEventListener('fh:refreshed', markDay);

  // In a long row of filters the chosen one is in sight, and so is the page among the pages.
  const showChosen = () => root.querySelectorAll('.fh-people-filter [aria-current], .fh-strip [aria-current]').forEach((a) => {
    const row = a.closest('ul');
    row.scrollLeft = a.offsetLeft - (row.clientWidth - a.offsetWidth) / 2;
  });
  showChosen();
  document.addEventListener('fh:refreshed', showChosen);

  // "Theo says..." ticks Theo under Who, until somebody ticks there.
  root.addEventListener('input', (event) => {
    const who = document.getElementById(event.target.dataset?.fhNames);
    if (!who || who.dataset.picked) return;
    const words = event.target.value.toLowerCase().split(/[^\p{L}\p{N}]+/u);
    const boxes = [...who.querySelectorAll('[data-fh-name]')];
    // "Papa and me": whoever writes. The server reads it the same way (all_about in src/16-capture.lua).
    const me = /(^|[^\p{L}])(and|with|&)\s+(me|i)(?![\p{L}'’])|^\s*(me|i)\s+(and|&)\s/iu.test(event.target.value);
    const isNamed = (box) => (me && box.matches('[data-fh-me]')) || box.dataset.fhWords.split(' ').some((word) => words.includes(word));
    // Those of an event stay until the words are read again (tickEvent).
    if (who.querySelector('[data-from-event]') && !boxes.some(isNamed)) return;
    const named = boxes.filter(isNamed);
    boxes.forEach((box) => {
      box.checked = named.length ? named.includes(box) : box.defaultChecked;
      box.toggleAttribute('data-from-words', named.includes(box));
      box.removeAttribute('data-from-event');
    });
    // Said where she looks before she taps the name, and unticks it.
    fromWords(who, named.length ? `${namesOf(named)}: ticked, from your words.` : '');
  });
  function namesOf(boxes) {
    return new Intl.ListFormat('en-GB').format(boxes.map((box) => box.dataset.fhName));
  }
  // She taps the name to choose it, and it was ticked already: then she reads what it did.
  function takenOff(box, who) {
    if (box.checked || !box.matches('[data-from-words], [data-from-event]')) return '';
    const left = [...who.querySelectorAll(':checked')];
    return `${box.dataset.fhName} taken off. Now it is about ${left.length ? namesOf(left) : 'all of you'}.`;
  }
  // Words that name nobody, but an event of that day, are about its people.
  function tickEvent(form, seen) {
    const who = document.getElementById(form.elements.text?.dataset.fhNames);
    const boxes = [...who?.querySelectorAll('[data-fh-name]') ?? []];
    if (!who || who.dataset.picked || boxes.some((box) => box.defaultChecked || box.matches('[data-from-words]'))) return;
    const ids = seen.event && !seen.event_off ? seen.person_ids.split(',') : [];
    boxes.forEach((box) => {
      box.checked = ids.includes(box.value);
      box.toggleAttribute('data-from-event', box.checked);
    });
    const ticked = boxes.filter((box) => box.checked);
    fromWords(who, ticked.length ? `${namesOf(ticked)}: ticked, because of “${seen.event}” that day.` : '');
  }
  // The event that the words name, and the box that says they are not about it. It stays while it is
  // ticked: that is the way back.
  function showEvent(form, { event_id: id, event, event_off: off }) {
    const box = form.elements.no_event;
    const row = box.closest('.fh-event');
    row.hidden = !id;
    if (!id) return;
    box.value = id;
    box.checked = Boolean(off);
    box.dataset.fhEvent = event;
    const name = event.length > 40 ? `${event.slice(0, 39)}…` : event;
    row.querySelector('p').textContent = form.id === 'fh-capture' ? '' : `Goes with the event “${name}”.`;
    row.querySelector('span').textContent = `Not about “${name}”`;
  }
  function fromWords(who, text) {
    const note = document.getElementById(`${who.id}-from`);
    if (note && note.textContent !== text) note.textContent = text;
  }
  root.addEventListener('change', (event) => {
    const el = event.target.matches('[type=checkbox]') ? event.target.closest('fieldset') : event.target.closest('select, [type=date]');
    if (!el) return;
    el.dataset.picked = '1';
    if (el.id) fromWords(el, el.matches('fieldset') ? takenOff(event.target, el) : document.getElementById(`${el.id}-from`)?.textContent ?? '');
  });
  // An event is about somebody too: with other ticks, or none, it is read again.
  root.addEventListener('change', (event) => {
    if (event.target.form?.id === 'memory-form' && event.target.matches('[type=checkbox]')) readDay(document.getElementById('memory-photos'));
  });

  // ---- Photos that were chosen -----------------------------------------------
  const readable = (iso) => new Date(`${iso}T00:00`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }).replace(',', '');

  // Sets When to the day the server reads out of the photos and the words, unless she did,
  // and says where it is from and what becomes of the photos' own days. `seen` is that
  // answer; `known` are the days of the photos.
  function showDay(input, known, seen) {
    const when = document.getElementById(input.dataset.fhWhen);
    const note = document.getElementById(`${input.dataset.fhWhen}-from`);
    const count = input.files.length;
    const one = count === 1;
    const several = new Set(known).size > 1;
    let text = '';
    if (when.dataset.fhAuto !== undefined && !when.dataset.picked) {
      when.value = seen.day || when.defaultValue || localDay(new Date());
      const own = several ? ' Each keeps its own.' : '';
      const words = `“${seen.said}”`;
      const others = several ? ' The photos are from different days.'
        : known.length && known[0] !== when.value ? ` ${one ? 'The photo is' : known.length === 1 ? 'One photo is' : 'The photos are'} from ${readable(known[0])} and ${known.length === 1 ? 'keeps' : 'keep'} that day.` : '';
      if (seen.day_from === 'words') text = `From your words, ${words}.${others}${own}`;
      else if (seen.day_from === 'around') text = `${seen.day_words ? `The album will say “${seen.day_words}”` : `About then, from your words, ${words}`}. Change it if you know the day.${others}${own}`;
      else if (seen.day_from === 'fits') text = `From the photos that fit your words, ${words}.${own}`;
      else if (seen.day_from === 'latest') text = `The photos are from different days, and this is the latest.${own}`;
      else if (seen.day_from === 'later') text = `The photos are from different days. This is the latest of the days with the most photos.${own}`;
      else if (seen.day_from === 'most') text = `From the photos: more are from this day than from any other.${own}`;
      else if (seen.day_from) text = several ? `From the photos: most are from this day.${own}` : one ? 'From the photo.' : 'From the photos.';
      else if (several) text = `The photos are from different days.${own}`;
      else if (count) text = one ? 'The photo does not say when it was taken, so it gets this day.' : 'The photos do not say when they were taken, so they get this day.';
      const dateless = known.length ? count - known.length : 0;
      if (dateless > 0) text += dateless === 1 ? ' One has no date and gets the day above.' : ` ${dateless} have no date and get the day above.`;
      if (!['words', 'around'].includes(seen.day_from) && seen.said_day && seen.said_day !== when.value) text += ` Your words say ${words}, ${readable(seen.said_day)}.`;
      if (seen.left_out) text += ` The card shows the day, so “${seen.left_out}” is left out of the text.`;
      text = text.trim();
    } else {
      const byHand = Boolean(when.value) && (when.dataset.fhAuto !== undefined || changed(when));
      const them = known.length === 1 ? 'it' : 'them';
      if (several) text = 'The photos keep the days they were taken on.';
      else if (known.length && known[0] !== when.value) text = `${one ? 'The photo is' : known.length === 1 ? 'One photo is' : 'The photos are'} from ${readable(known[0])} and ${known.length === 1 ? 'keeps' : 'keep'} that day.`;
      if (text && byHand) text += ` Once this is saved, one tap gives ${them} the day above.`;
      // The photos that are with the memory already.
      const before = byHand && when.dataset.fhDays ? when.dataset.fhDays.split(',') : [];
      const along = before.filter((day) => day === when.defaultValue).length;
      const others = before.filter((day) => day !== when.defaultValue && day !== when.value).length;
      if (along) text += before.length === 1 ? ' Its photo gets this day too.' : along === before.length ? ' Its photos get this day too.' : ` ${along} of its photos ${along === 1 ? 'gets' : 'get'} this day too.`;
      if (others) text += ` ${others === 1 ? 'One photo is' : `${others} photos are`} from another day: once this is saved, one tap gives ${others === 1 ? 'it' : 'them'} this one.`;
      text = text.trim();
    }
    if (note.textContent !== text) note.textContent = text;
  }

  // The same for a form of the Memories page, which asks for itself; the capture box asks
  // when it reads its line.
  const dayAsked = new WeakMap();
  async function readDay(input) {
    // A recipe is of no day.
    if (!input.dataset.fhWhen) return;
    const mine = {};
    dayAsked.set(input, mine);
    const known = await daysOf(input.files);
    const when = document.getElementById(input.dataset.fhWhen);
    const auto = when?.dataset.fhAuto !== undefined;
    const text = auto ? [...input.form.elements.text.value.trim()].slice(0, 1000).join('') : '';
    const who = auto ? document.getElementById(input.form.elements.text.dataset.fhNames) : null;
    const hand = { kind: 'memory' };
    if (when?.dataset.picked) hand.date = when.value;
    if (who?.dataset.picked) hand.person_ids = [...who.querySelectorAll(':checked')].map((box) => box.value).join();
    const not = input.form.elements.no_event;
    const seen = text || (auto && known.length) ? await fetch(`${api}/parse?${new URLSearchParams({ text, ...hand, touched: Object.keys(hand).join(' '), no_event: not?.checked ? not.value : '', photo_days: known.join() })}`)
      .then((response) => (response.ok ? response.json() : null)).catch(() => null) : {};
    // Another choice, another word or another render meanwhile, or no answer.
    if (seen && mine === dayAsked.get(input) && input.isConnected) {
      showDay(input, known, seen);
      if (auto) tickEvent(input.form, seen);
      if (auto && not && !input.form.dataset.fhArgs) showEvent(input.form, seen);
    }
  }

  root.addEventListener('change', async (event) => {
    const input = event.target;
    const own = input.form?.id === 'fh-capture';
    if (input.matches('[type=date]') && !own) root.querySelectorAll(`[data-fh-when="${input.id}"]`).forEach((photos) => readDay(photos));
    // (With `data-fh-files` it takes a PDF as well, and the page's other script looks at what was chosen.)
    if (!input.matches('[data-fh-photos]:not([data-fh-files])')) return;
    const wrong = sift(input);
    // The day is there at once; whether 45 photos can be read takes a moment.
    if (!own) await readDay(input);
    const files = await wrong;
    if (!files.length) return;
    sayLeftOut(files, input);
    const field = document.getElementById(input.id);
    if (own) field.dispatchEvent(new CustomEvent('fh:sifted', { bubbles: true }));
    else if (field) await readDay(field);
    if (field?.form?.id === 'memory-form') keepDraft();
  });

  // A day to come is told in the hub's words, and not in those of the browser.
  root.addEventListener('invalid', (event) => {
    if (!event.target.validity.rangeOverflow || !event.target.matches('[type=date]')) return;
    event.preventDefault();
    say('That day is still to come. Choose today or an earlier day.', { bad: true });
    event.target.focus();
  }, true);

  // Reads the day out of the words while she writes.
  let reading = 0;
  root.addEventListener('input', (event) => {
    const area = event.target;
    const id = area.dataset?.fhDay;
    if (!id) return;
    clearTimeout(reading);
    reading = setTimeout(() => {
      const photos = root.querySelector(`[data-fh-when="${id}"]`);
      if (photos) readDay(photos);
    }, 300);
  });
  document.addEventListener('fh:refreshed', () => {
    live().querySelectorAll('[data-fh-photos]').forEach((input) => input.form.dataset.dirty && readDay(input));
  });

  // ---- The form of the Memories page, one line on a phone until it is needed --
  const noteForm = () => document.getElementById('memory-form');
  let composing = false;
  function openCompose(open = true) {
    composing = open;
    // An album with nothing in it has it open from the start.
    const box = document.getElementById('memory-compose');
    if (box && (open || !box.dataset.open)) box.classList.toggle('fh-compose--open', open);
  }
  root.addEventListener('click', (event) => {
    const button = event.target.closest('#memory-open, #memory-open-photos');
    if (!button) return;
    openCompose();
    // She is on to the next one, and needs what lies under the message.
    if (!busy && !queue.length) toast.hidden = true;
    document.getElementById('memory-text').focus();
    // All of the form is in sight, Save included.
    document.getElementById('memory-compose').scrollIntoView();
    if (button.id === 'memory-open-photos') document.getElementById('memory-photos').click();
  });
  document.addEventListener('fh:refreshed', () => composing && openCompose());
  // Folds the form again. What she has written goes, and is one tap away.
  root.addEventListener('click', (event) => {
    if (event.target.id !== 'memory-cancel') return;
    const form = noteForm();
    const draft = { ...drafted(form), files: [...form.querySelector('[data-fh-photos]').files] };
    emptyMemory();
    openCompose(false);
    document.getElementById('memory-open').focus();
    if (draft.text.trim() || draft.photos) say('Not saved.', { stay: true, offered: { label: 'Bring it back', op: { draft } } });
    else toast.hidden = true;
  });

  // On a phone Save stays at the bottom of the screen while the form goes on below it, except
  // where it would lie over a name or the day: then it is only at the end of the form. Looked at
  // when the page has come to rest, so that it does not flicker while she scrolls.
  let resting = 0;
  function pinSave() {
    const row = noteForm()?.querySelector('.fh-remember__save');
    if (!row) return;
    row.classList.remove('fh-remember__save--free');
    const { top, bottom } = row.getBoundingClientRect();
    row.classList.toggle('fh-remember__save--free', [...noteForm().querySelectorAll('.fh-kind, [type=date]')].some((el) => {
      const box = el.getBoundingClientRect();
      return box.top < bottom && box.bottom > top;
    }));
  }
  const soon = () => { clearTimeout(resting); resting = setTimeout(pinSave, 100); };
  const grown = new ResizeObserver(pinSave);
  const watchForm = () => { grown.disconnect(); if (noteForm()) grown.observe(noteForm()); };
  for (const name of ['scroll', 'resize']) addEventListener(name, soon, { passive: true });
  document.addEventListener('fh:refreshed', watchForm);
  watchForm();

  // ---- A memory that was not saved yet ---------------------------------------
  // Kept on this device, so that a reload or a call in between loses no words. Its photos
  // are kept as well, where the browser has the room (keepFiles).
  // What is begun about an event has a place of its own: it is no more of the other one.
  const eventId = (form) => (form.dataset.fhThen ? JSON.parse(form.dataset.fhArgs).event_id : '');
  const draftKey = () => `family-hub-memory${eventId(noteForm()) && `:${eventId(noteForm())}`}`;
  let restored = null;

  function dropDraft() {
    restored = null;
    try { localStorage.removeItem(draftKey()); } catch { /* a browser that keeps nothing */ }
    const box = document.getElementById('memory-draft');
    if (box) box.hidden = true;
  }

  // The form as it is, to be filled in again.
  function drafted(form) {
    const who = document.getElementById('memory-who');
    const { date, text, no_event: not } = form.elements;
    // Of an event all of it was given, and is not read from the words once more.
    const given = form.dataset.fhArgs;
    return {
      text: text.value, at: restored?.at ?? Date.now(), photos: form.querySelector('[data-fh-photos]').files.length > 0 || Boolean(restored?.photos),
      who: (given || who?.dataset.picked) && who && [...who.querySelectorAll(':checked')].map((box) => box.value), date: (given || date.dataset.picked) && date.value,
      given, event: (given || not.checked) && { event_id: not.value, event: not.dataset.fhEvent, event_off: not.checked },
    };
  }

  function keepDraft() {
    const draft = drafted(noteForm());
    if (!draft.text.trim() && !draft.photos) {
      dropDraft();
      return;
    }
    try { localStorage.setItem(draftKey(), JSON.stringify(draft)); } catch { /* a browser that keeps nothing */ }
  }

  // The line above a form that was filled in again: of when it is, and what is missing.
  function tellDraft(box, draft) {
    const at = new Date(draft.at);
    const time = at.toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
    const day = localDay(at) === localDay(new Date()) ? 'today' : readable(localDay(at));
    box.hidden = false;
    box.querySelector('p').textContent = `Draft from ${day}, ${time}. ${draft.photos ? 'Choose its photos again.' : 'Not saved yet.'}`;
  }
  function showDraft() {
    const box = document.getElementById('memory-draft');
    if (box && restored) tellDraft(box, restored);
  }

  // Puts a draft into the form, unless she is writing there already.
  function fillMemory({ files = [], ...draft }) {
    const form = noteForm();
    const photos = form?.querySelector('[data-fh-photos]');
    if (!form || form.elements.text.value.trim() || photos.files.length) return;
    restored = { ...draft, photos: draft.photos && !files.length };
    openCompose();
    form.elements.text.value = draft.text;
    form.dataset.dirty = '1';
    const who = document.getElementById('memory-who');
    if (draft.who && who) {
      who.dataset.picked = '1';
      who.querySelectorAll('[data-fh-name]').forEach((el) => { el.checked = draft.who.includes(el.value); });
    }
    if (draft.date) {
      form.elements.date.value = draft.date;
      form.elements.date.dataset.picked = '1';
    }
    if (draft.given) form.dataset.fhArgs = draft.given;
    if (draft.event) showEvent(form, draft.event);
    if (files.length) setPhotos(photos, files);
    filling = true;
    form.elements.text.dispatchEvent(new Event('input', { bubbles: true }));
    filling = false;
    showDraft();
  }

  async function restoreDraft() {
    let draft = null;
    try { draft = noteForm() && JSON.parse(localStorage.getItem(draftKey())); } catch { /* none that can be read */ }
    if (!draft) return;
    // The words at once, and the photos when they are there.
    if (draft.text && !draft.photos) {
      fillMemory(draft);
      return;
    }
    const files = await keptFiles(noteForm().querySelector('[data-fh-photos]'));
    if (draft.text || files.length) fillMemory({ ...draft, files });
    else dropDraft();
  }

  for (const kind of ['input', 'change']) {
    root.addEventListener(kind, (event) => { if (event.target.form?.id === 'memory-form') keepDraft(); });
  }
  function emptyMemory() {
    const form = noteForm();
    form.reset();
    delete form.dataset.dirty;
    if (!form.dataset.fhThen) {
      delete form.dataset.fhArgs;
      showEvent(form, {});
    }
    form.querySelectorAll('[data-picked]').forEach((el) => { delete el.dataset.picked; });
    fromWords(document.getElementById('memory-who') ?? form, '');
    dropDraft();
    readDay(form.querySelector('[data-fh-photos]'));
  }
  root.addEventListener('click', (event) => {
    if (event.target.id !== 'memory-draft-discard') return;
    emptyMemory();
    noteForm().elements.text.focus();
  });
  document.addEventListener('fh:refreshed', showDraft);
  restoreDraft();

  // ---- A longer form that was not saved yet: a recipe ------------------------
  // The words of its fields stay on this device until they are saved or discarded.
  const draftOf = (form) => `family-hub-draft:${form.id}`;
  const fieldsOf = (form) => [...form.elements].filter((el) => el.matches('textarea, input[type=text]'));
  const textBefore = (form) => JSON.stringify(fieldsOf(form).map((el) => el.defaultValue));
  function keepForm(form) {
    const words = Object.fromEntries(fieldsOf(form).map((el) => [el.name, el.value]));
    // What is changed goes back only over the text it was changed from.
    const begun = form.dataset.fhPartial !== undefined;
    const changes = !begun || fieldsOf(form).some(changed);
    if (begun) words.was = textBefore(form);
    // Photos are not kept, but that there were some.
    const photos = photosOf(form).reduce((sum, input) => sum + input.files.length, 0);
    if (photos) words.photos = String(photos);
    try {
      if (changes && Object.values(words).some((text) => text.trim())) localStorage.setItem(draftOf(form), JSON.stringify(words));
      else localStorage.removeItem(draftOf(form));
    } catch { /* a browser that keeps nothing */ }
  }
  function dropForm(form) {
    try { localStorage.removeItem(draftOf(form)); } catch { /* a browser that keeps nothing */ }
    const told = form.querySelector('.fh-draft');
    if (told) told.hidden = true;
  }
  function fillForms() {
    for (const form of live()?.querySelectorAll('[data-fh-draft]') ?? []) {
      let words = null;
      try { words = JSON.parse(localStorage.getItem(draftOf(form))); } catch { /* none that can be read */ }
      // A form that was opened for another dish starts with that one.
      const other = words?.was !== undefined ? words.was !== textBefore(form) : ['name', 'link'].some((field) => form.elements[field]?.defaultValue && form.elements[field].defaultValue !== words?.[field]);
      if (!words || form.dataset.dirty || other) continue;
      fieldsOf(form).forEach((el) => { el.value = words[el.name] ?? el.value; });
      form.dataset.dirty = '1';
      const around = form.closest('details');
      // What was begun waits behind its button: she may have come for something else.
      if (words.was === undefined && !around.open) {
        const button = around.querySelector('summary');
        button.dataset.fhLabel ??= button.textContent;
        button.textContent = `Unfinished recipe${words.name?.trim() ? `: ${words.name.trim()}` : ''}`;
      } else around.open = true;
      for (const fold of form.querySelectorAll('details')) fold.open = !!words.photos || fieldsOf(form).some((el) => el.value && fold.contains(el));
      const told = form.querySelector('.fh-draft');
      told.querySelector('p').textContent = `${words.was === undefined ? 'You had begun this one. It is' : 'You had begun to change this. It is'} not saved yet.${words.photos ? ` Add the ${words.photos === '1' ? 'photo' : 'photos'} again.` : ''}`;
      told.hidden = false;
    }
  }
  for (const kind of ['input', 'change']) {
    root.addEventListener(kind, (event) => { if (event.target.form?.matches('[data-fh-draft]')) keepForm(event.target.form); });
  }
  root.addEventListener('click', (event) => {
    const form = event.target.closest('[data-fh-discard]')?.form;
    if (!form) return;
    form.reset();
    delete form.dataset.dirty;
    dropForm(form);
    const button = form.closest('details').querySelector('summary');
    button.textContent = button.dataset.fhLabel ?? button.textContent;
    fieldsOf(form)[0].focus();
  });
  fillForms();

  // ---- The panel of the photos without words ----------------------------------
  // Opened from the dots of one, with the others of that month to tick as well, or for
  // the photos that were just added.
  const panel = document.getElementById('photos-panel');
  let facts = new Map();
  let opener = '';

  const chosenPhotos = () => [...panel.querySelectorAll('#photos-chosen :checked')].map((box) => facts.get(Number(box.value)));

  // The memories of those days, which the photos can join with one tap.
  let nearAsked = 0;
  async function showNear(some) {
    const mine = ++nearAsked;
    const box = document.getElementById('photos-near');
    box.hidden = true;
    if (!some.length || !some.every(({ day }) => day)) return;
    const photo_days = [...new Set(some.map(({ day }) => day))].join();
    const seen = await fetch(`${api}/near?${new URLSearchParams({ photo_days })}`).then((response) => response.json()).catch(() => null);
    if (mine !== nearAsked || !seen?.memories) return;
    box.replaceChildren(...seen.memories.map(({ id, label }) => {
      const button = document.createElement('button');
      Object.assign(button, { type: 'button', className: 'fh-btn', textContent: `Put with: ${label}` });
      button.addEventListener('click', async () => {
        if (await act({ op: 'photos_join', id, ids: some.map((photo) => photo.id) }, button)) panel.close();
      });
      return button;
    }));
    box.hidden = false;
  }

  // Shows what is true of all the chosen ones, as long as she has set nothing else.
  function showChosenPhotos() {
    const some = chosenPhotos();
    const count = some.length === 1 ? '1 photo' : `${some.length} photos`;
    document.getElementById('photos-title').textContent = count;
    document.getElementById('photos-delete-text').textContent = `Delete ${count} for good?`;
    const who = document.getElementById('photos-who');
    who?.querySelectorAll('[data-fh-name]').forEach((box) => {
      const all = some.length > 0 && some.every((photo) => photo.who?.includes(Number(box.value)));
      box.defaultChecked = all;
      if (!who.dataset.picked) box.checked = all;
    });
    const date = document.getElementById('photos-date');
    const chosen = date.dataset.picked && date.value;
    date.defaultValue = some.length && some.every(({ day }) => day === some[0].day) ? some[0].day ?? '' : '';
    date.value = chosen || date.defaultValue;
    const unknown = some.filter(({ day }) => !day).length;
    document.getElementById('photos-date-from').textContent = date.defaultValue || !some.length ? ''
      : unknown === some.length ? `The day ${unknown === 1 ? 'it was' : 'they were'} taken is not known yet.`
        : 'They are from different days, and keep them unless you choose one.';
    // The words under one photo are put right here; for any other they make a memory.
    const words = document.getElementById('photos-text');
    const typed = words.value !== words.defaultValue;
    const caption = some.length === 1 ? some[0].words ?? '' : '';
    words.defaultValue = caption;
    if (!typed) words.value = caption;
    document.getElementById('photos-text-hint').textContent = caption ? 'The words under the photo.' : 'With a few words this becomes a memory.';
    showNear(some);
    const everyone = facts.size;
    document.querySelector('#photos-chosen legend').textContent = everyone > 1 ? 'Tick the photos to change together' : 'This photo';
    const all = document.getElementById('photos-all');
    all.hidden = everyone < 2;
    all.textContent = some.length === everyone ? 'Tick none' : `Tick all ${everyone}`;
  }

  function openPhotos(photos, ticked, from = '') {
    const form = document.getElementById('photos-form');
    form.reset();
    form.querySelectorAll('[data-picked]').forEach((el) => { delete el.dataset.picked; });
    document.getElementById('photos-delete').open = false;
    facts = new Map(photos.map((photo) => [photo.id, photo]));
    opener = from;
    document.querySelector('#photos-chosen ul').replaceChildren(...photos.map(({ id, label }, i) => {
      const item = document.createElement('li');
      item.innerHTML = '<label class="fh-tickpic"><img alt="" loading="lazy" decoding="async"><span><input type="checkbox"> <span></span></span></label>';
      item.querySelector('img').src = `/v1/resource/preview?id=${id}&height=300`;
      const box = item.querySelector('input');
      Object.assign(box, { value: id, checked: ticked.includes(id) });
      box.setAttribute('aria-label', label ?? `Photo ${i + 1}`);
      return item;
    }));
    const who = document.getElementById('photos-who');
    if (who) fromWords(who, '');
    showChosenPhotos();
    // A message, and its Undo, is above the panel and not behind it.
    panel.append(toast);
    toast.hidden = true;
    panel.showModal();
    document.getElementById('photos-title').focus();
  }

  if (panel) {
    const form = document.getElementById('photos-form');
    form.sync = () => {
      const who = [...form.querySelectorAll('#photos-who [data-fh-name]')].filter((box) => box.defaultChecked).map((box) => box.value);
      const some = chosenPhotos();
      form.dataset.fhArgs = JSON.stringify({ ids: some.map(({ id }) => id), was_people: who, caption: some.length === 1 && Boolean(some[0].words) });
    };
    form.addEventListener('fh:saved', () => panel.close());
    panel.addEventListener('close', () => {
      root.append(toast);
      const back = document.getElementById(opener)?.querySelector('[data-fh-photo]') ?? document.getElementById('album-h') ?? document.getElementById('fh-capture-text');
      if (back.matches('h2')) back.tabIndex = -1;
      back.focus({ preventScroll: true });
    });
    panel.addEventListener('change', (event) => { if (event.target.closest('#photos-chosen')) showChosenPhotos(); });
    document.getElementById('photos-delete').addEventListener('toggle', (event) => { if (event.target.open) event.target.scrollIntoView({ block: 'end' }); });
    document.getElementById('photos-close').addEventListener('click', () => panel.close());
    document.getElementById('photos-all').addEventListener('click', () => {
      const boxes = [...panel.querySelectorAll('#photos-chosen input')];
      const all = boxes.every((box) => box.checked);
      boxes.forEach((box) => { box.checked = !all; });
      showChosenPhotos();
    });
    document.getElementById('photos-delete-now').addEventListener('click', async (event) => {
      if (await act({ op: 'photos_delete', ids: chosenPhotos().map(({ id }) => id) }, event.currentTarget)) panel.close();
    });
    root.addEventListener('click', (event) => {
      // "Day not known" opens the same panel, at its date.
      const day = event.target.closest('[data-fh-set-day]');
      const dots = day ? day.closest('li').querySelector('[data-fh-photo]') : event.target.closest('[data-fh-photo]');
      if (!dots) return;
      const month = [...dots.closest('[data-fh-photos-of]').querySelectorAll('[data-fh-photo]')]
        .map((el) => ({ ...JSON.parse(el.dataset.fhPhoto), label: el.getAttribute('aria-label').replace(/^Change: /, '') }));
      const { id } = JSON.parse(dots.dataset.fhPhoto);
      openPhotos(month, [id], `resource-${id}`);
      if (day) document.getElementById('photos-date').focus();
    });
  }

  // ---- Photos that came into the library another way ---------------------------
  // The album's photos without a day: read out of a few files once the page is there, and
  // told when some of them have moved. Not while she is at something, or a message with its
  // Undo is still there.
  const atRest = () => toast.hidden && !busy && !queue.length && !settle && !panel.open && !occupied() && !document.activeElement?.value;
  async function readDays(more = false) {
    const wanted = await fetch(`${api}/undated${more ? '?n=100' : ''}`).then((response) => response.json()).catch(() => null);
    if (!wanted?.photos) return;
    if (more) say(`Reading the days of ${wanted.photos.length} photos…`, { stay: true });
    const found = await libraryDays(wanted.photos);
    if (!Object.keys(found).length) return;
    while (!more && !atRest()) await new Promise((resolve) => { setTimeout(resolve, 500); });
    const answer = await post({ op: 'photo_days', found }).catch(() => null);
    if (answer?.changed) await refresh({ quiet: !more }).catch(() => {});
    const others = answer && wanted.more ? { label: 'Look at more photos', op: { days: true } } : null;
    if (answer?.message) say(answer.message, { undoOp: answer.undo, url: answer.url, offered: others });
    else if (more) say('These photos do not say when they were taken.', { offered: others });
  }
  if (panel) addEventListener('load', () => setTimeout(readDays, 300));

  // Pictures outside of the album: the ticked ones go with the day of their file.
  root.addEventListener('click', (event) => {
    const button = event.target.closest('[data-fh-tick-all]');
    if (!button) return;
    const boxes = [...button.form.querySelectorAll('[data-fh-file]')];
    const all = boxes.every((box) => box.checked);
    boxes.forEach((box) => { box.checked = !all; });
    button.textContent = all ? 'Tick all' : 'Tick none';
    button.form.dataset.dirty = '1';
  });

  // Prints once the pictures of the pages are there: paper cannot load them later. The ones
  // folded away below their month are not printed, and a browser does not load them either.
  // One that does not come holds up nothing for ever: no longer than this without the next one,
  // nor than the second for all of them.
  const PRINT_WAIT = 10000;
  const PRINT_LONGEST = 90000;
  const onPaper = () => [...root.querySelectorAll('.fh-print img')].filter((img) => !img.closest('.fh-book__others'));

  // The pictures of a row are as high as each other by their widths and heights, and the server
  // does not know which of them a phone has turned.
  const PAPER_ROW = '.fh-row > li';
  function trueShape(img) {
    if (img.naturalWidth) img.closest(PAPER_ROW)?.style.setProperty('--r', (img.naturalWidth / img.naturalHeight).toFixed(3));
  }
  root.addEventListener('load', (event) => { if (event.target.matches('img')) trueShape(event.target); }, true);
  const trueShapes = () => root.querySelectorAll('.fh-row img').forEach(trueShape);
  trueShapes();
  document.addEventListener('fh:refreshed', trueShapes);

  // The server's small pictures end at 600 pixels, which is soft on paper. So the photo itself
  // is made as large as paper needs, here and once, and stands in the page instead. What the
  // browser cannot read, or what is no larger, stays as it was. By the address of the photo.
  const PAPER_PIXELS = 1600;
  const sharp = new Map();
  let fetched = 0;
  async function forPaper(link, small) {
    const response = await fetch(link.href, { signal: AbortSignal.timeout(PRINT_LONGEST) });
    if (!response.ok) return null;
    const file = await response.blob();
    fetched += file.size;
    const photo = await createImageBitmap(file);
    const long = Math.max(photo.width, photo.height);
    if (long <= small) return null;
    const scale = Math.min(1, PAPER_PIXELS / long);
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(photo.width * scale);
    canvas.height = Math.round(photo.height * scale);
    const pen = canvas.getContext('2d');
    pen.fillStyle = '#fff';
    pen.fillRect(0, 0, canvas.width, canvas.height);
    pen.drawImage(photo, 0, 0, canvas.width, canvas.height);
    photo.close();
    const made = await new Promise((resolve) => { canvas.toBlob(resolve, 'image/jpeg', 0.88); });
    return made && URL.createObjectURL(made);
  }
  // Three at a time: a photo of a phone is large until it is made smaller.
  const making = [];
  let hands = 3;
  async function make() {
    if (!hands || !making.length) return;
    hands--;
    await making.shift()();
    hands++;
    make();
  }
  function sharpen(img) {
    const link = img.closest('a.fh-pic:not(.fh-pic--video)');
    if (!link) return Promise.resolve();
    if (!sharp.has(link.href)) {
      sharp.set(link.href, new Promise((resolve) => {
        making.push(() => forPaper(link, Math.max(img.naturalWidth, img.naturalHeight)).catch(() => null).then(resolve));
      }));
      make();
    }
    return sharp.get(link.href).then((url) => {
      if (url && img.src !== url) img.src = url;
      return img.decode().catch(() => {});
    });
  }
  // The menu of the browser prints without asking the page, so on a computer they are made as
  // soon as the page is there. A phone does it when she taps Print.
  const PAPER_AHEAD = 100e6;
  async function sharpenAhead() {
    for (const img of onPaper()) {
      const { href } = img.closest('a') ?? {};
      if (!sharp.has(href) && (fetched > PAPER_AHEAD || navigator.connection?.saveData || !matchMedia('(min-width: 48rem)').matches)) continue;
      img.loading = 'eager';
      if (sharp.has(href)) sharpen(img); else await img.decode().catch(() => {}).then(() => sharpen(img));
    }
  }
  sharpenAhead();
  document.addEventListener('fh:refreshed', sharpenAhead);
  root.addEventListener('click', async (event) => {
    const button = event.target.closest('[data-fh-print]');
    if (!button || button.classList.contains('fh-busy')) return;
    const label = button.textContent;
    button.classList.add('fh-busy');
    const wait = document.getElementById('print-wait');
    try {
      const begun = Date.now();
      let moved = begun;
      const loaded = Promise.all(onPaper().map(async (img) => {
        img.loading = 'eager';
        await sharpen(img);
        moved = Date.now();
      }));
      // Not said when they are there already.
      const told = setTimeout(() => {
        button.textContent = 'Loading photos…';
        wait.textContent = 'Loading photos…';
      }, 150);
      let watch = 0;
      await Promise.race([loaded, new Promise((resolve) => {
        watch = setInterval(() => { if (Date.now() - moved > PRINT_WAIT || Date.now() - begun > PRINT_LONGEST) resolve(); }, 250);
      })]);
      clearInterval(watch);
      clearTimeout(told);
    } finally {
      button.textContent = label;
      wait.textContent = '';
      button.classList.remove('fh-busy');
    }
    print();
  });

  root.querySelectorAll('details[data-fh-wide]').forEach((d) => {
    if (matchMedia(`(min-width: ${d.dataset.fhWide})`).matches) d.open = true;
  });

  // A short saying beside a tall photo leaves no gap: each card takes as many of the
  // grid's low rows as it is high, and the next one goes where there is more room. The last
  // ones are tried on either side, so that both columns end as near to each other as they can.
  const twoColumns = matchMedia('(min-width: 48rem)');
  const sides = new WeakMap();
  function chooseSides(cards) {
    const ends = [0, 0];
    const last = Math.max(1, cards.length - 7);
    cards.slice(0, last).forEach((card) => {
      const side = ends[0] <= ends[1] ? 0 : 1;
      sides.set(card, { side, of: cards.length });
      ends[side] += card.offsetHeight + 12;
    });
    const rest = cards.slice(last);
    let best = null;
    for (let way = 0; way < 2 ** rest.length; way++) {
      const [left, right] = rest.reduce((sum, card, i) => { sum[way >> i & 1] += card.offsetHeight + 12; return sum; }, [...ends]);
      const apart = Math.abs(left - right);
      // Of ways that are as good to the eye, the one closest to turn and turn about.
      const turns = rest.filter((_, i) => i && (way >> i & 1) === (way >> i - 1 & 1)).length;
      const cost = Math.max(apart, 48) + turns * 8;
      if (!best || cost < best.cost) best = { way, cost };
    }
    rest.forEach((card, i) => sides.set(card, { side: best.way >> i & 1, of: cards.length }));
  }
  const awaited = new WeakMap();
  function placeCards(list) {
    const cards = [...list.children];
    const coming = [...list.querySelectorAll('.fh-pic > img')].filter((img) => !img.complete).length;
    // Once chosen, a card stays on its side when one of them is unfolded. A photo that arrives
    // makes its card higher, so then the sides are chosen again.
    const arrived = coming < awaited.get(list);
    if (twoColumns.matches && cards.length > 1 && (arrived || cards.some((card) => sides.get(card)?.of !== cards.length))) {
      chooseSides(cards);
      awaited.set(list, coming);
    }
    const ends = [1, 1];
    for (const card of cards) {
      const high = Math.ceil(card.offsetHeight) + 12;
      const side = sides.get(card)?.side ?? 0;
      card.style.gridArea = !twoColumns.matches ? '' : cards.length > 1 ? `${ends[side]} / ${side + 1} / span ${high}` : `auto / auto / span ${high}`;
      ends[side] += high;
    }
  }
  const heights = new ResizeObserver((cards) => {
    new Set(cards.map(({ target }) => target.parentElement)).forEach((list) => list && placeCards(list));
  });
  function stackCards() {
    heights.disconnect();
    live().querySelectorAll('.fh-album .fh-memories').forEach((list) => {
      list.classList.toggle('fh-memories--stacked', twoColumns.matches);
      for (const card of list.children) heights.observe(card);
    });
  }
  twoColumns.addEventListener('change', stackCards);
  document.addEventListener('fh:refreshed', stackCards);
  stackCards();

  // A link to something that is folded away opens it.
  function openHash() {
    const id = decodeURIComponent(location.hash.slice(1));
    if (['new-memory', 'memory-text', 'memory-photos'].includes(id)) {
      openCompose();
      document.getElementById(id)?.scrollIntoView();
      if (id === 'memory-photos') document.getElementById(id)?.focus();
    }
    // From its own page: the menu of that chore, on its day.
    const wanted = /^do-(\w+)-(\d+)$/.exec(id);
    if (wanted) {
      const panels = [...document.querySelectorAll('details.fh-pop')].filter((one) => new RegExp(`-${wanted[1]}-${wanted[2]}(-|$)`).test(one.id) && !one.closest('.fh-paused'));
      const panel = panels.find((one) => one.checkVisibility?.() ?? true) ?? panels[0];
      if (panel) {
        for (let fold = panel.parentElement?.closest('details'); fold; fold = fold.parentElement?.closest('details')) fold.open = true;
        panel.open = true;
        panel.querySelector('summary').focus({ preventScroll: true });
        (panel.closest('li') ?? panel).scrollIntoView({ block: 'center' });
        // "Somebody else…" has chosen what they are already: who it is comes next.
        const next = panel.querySelector('[data-fh-first]');
        next?.focus({ preventScroll: true });
        next?.scrollIntoView({ block: 'center' });
      }
      return;
    }
    // A day gone by, on a phone.
    if (document.getElementById(id)?.matches('.fh-week__col--past')) {
      const earlier = document.getElementById('week-earlier');
      if (earlier && !earlier.open) {
        earlier.open = true;
        document.getElementById(id).scrollIntoView();
      }
    }
    const fold = id && (document.getElementById(`${id}-fold`) ?? document.getElementById(id)?.closest('details'));
    // It may stand in another one: the list of a trip, among the things of that week.
    const around = fold?.parentElement?.closest('details');
    if (fold && (!fold.open || (around && !around.open))) {
      if (around) around.open = true;
      fold.open = true;
      document.getElementById(id)?.scrollIntoView();
    }
  }
  addEventListener('hashchange', openHash);
  // A link to where the address points already changes nothing in it.
  root.addEventListener('click', (event) => { if (event.target.closest('a')?.hash === location.hash && location.hash) setTimeout(openHash); });
  openHash();
  // "Say for how many" leads to that field.
  if (location.hash.endsWith('-servings')) document.getElementById(location.hash.slice(1))?.focus();
  // Somebody came to write down one recipe: its name is there, so on to what is not.
  const started = root.querySelector('[data-fh-start]');
  // After the browser has gone to the form, which takes the focus away.
  if (started) addEventListener('load', () => setTimeout(() => ([...started.elements].find((el) => (el.required || el.matches('textarea')) && !el.value) ?? started).focus(), 100));

  // The ideas under the dinners are for the empty day she goes to, or for the one from whose
  // panel she asked for all of the recipes.
  function ideasFor({ name, day, was = '' }) {
    const ideas = live().querySelector('[data-fh-ideas]');
    if (!ideas) return;
    const old = ideas.dataset.fhIdeas;
    ideas.hidden = false;
    ideas.dataset.fhIdeas = name;
    ideas.querySelector('p span').textContent = day;
    ideas.querySelectorAll('[data-fh-do]').forEach((button) => {
      const { op, week, [old]: dish } = JSON.parse(button.dataset.fhDo);
      button.dataset.fhDo = JSON.stringify({ op, week, [name]: dish, [`was_${name}`]: was });
    });
  }
  const ideasAt = (field) => ideasFor({ name: field.name, day: field.labels[0].lastElementChild.textContent.split(' ')[0] });
  root.addEventListener('focusin', ({ target }) => { if (target.matches('#plan-form input') && !target.value) ideasAt(target); });
  // What she types is the dinner of that day: the ideas go on to the next empty one, and come back
  // when she clears it.
  root.addEventListener('input', ({ target }) => {
    if (!target.matches('#plan-form input')) return;
    const days = [...target.form.querySelectorAll('.fh-plan__day input')];
    const at = days.indexOf(target);
    const next = target.value ? [...days.slice(at + 1), ...days.slice(0, at)].find((day) => !day.value && !day.dataset.fhAway) : target;
    if (next) ideasAt(next);
  });
  // The day has its dinner once an idea is tapped: a second tap is for the next one.
  root.addEventListener('click', ({ target }) => {
    const button = target.closest('[data-fh-ideas] [data-fh-do]');
    if (!button) return;
    const { name } = { name: button.closest('[data-fh-ideas]').dataset.fhIdeas };
    setTimeout(() => {
      const days = [...document.querySelectorAll('#plan-form .fh-plan__day input')];
      const at = days.findIndex((day) => day.name === name);
      const next = [...days.slice(at + 1), ...days.slice(0, Math.max(at, 0))].find((day) => !day.value && !day.dataset.taken && !day.dataset.fhAway);
      if (days[at]) days[at].dataset.taken = '1';
      if (next) ideasAt(next);
    });
  });
  root.addEventListener('click', (event) => {
    const link = event.target.closest('[data-fh-ideas-for]');
    if (!link) return;
    event.preventDefault();
    ideasFor(JSON.parse(link.dataset.fhIdeasFor));
    pops();
    const all = document.getElementById('plan-more');
    all.open = true;
    all.parentElement.scrollIntoView();
    all.querySelector('summary').focus({ preventScroll: true });
  });

  // ---- "Add" on a day: the line fills in the fields below it, as the capture box does ---
  const hand = (form) => new Set((form.dataset.touched ?? '').split(' ').filter(Boolean));
  let typing = 0;
  let readings = 0;
  // What stood in the field before the last key. Another line typed over all of it starts afresh:
  // what she chose was for the old one.
  const stood = new WeakMap();
  root.addEventListener('beforeinput', ({ target }) => { if (target.name === 'text') stood.set(target, target.value.trim()); });
  const anotherLine = (field) => {
    const [old, now] = [stood.get(field) ?? '', field.value.trim()];
    return old.length > 3 && now !== '' && (now.length < 2 || (!old.includes(now) && !old.split(/\s+/).some((word) => now.includes(word))));
  };
  // What goes on the shopping list has no person, time or rhythm.
  function forList(form, on, may = false) {
    form.querySelector('[data-shop]').hidden = !on && !may;
    form.querySelector('.fh-fields').hidden = on;
  }
  root.addEventListener('reset', ({ target }) => { if (target.matches('[data-fh-reads]')) forList(target, false); });

  // An empty cell of the week: the panel of that day's "Add" opens for that person, under the
  // cell, so that the other days of the same person stay in view. Without room there, over it,
  // and at last beside the day.
  root.addEventListener('click', (event) => {
    const cell = event.target.closest('[data-fh-add]');
    if (!cell) return;
    const pop = document.getElementById(cell.dataset.fhAdd);
    const panel = pop.querySelector('.fh-pop__body');
    const form = pop.querySelector('form');
    // A line begun in another cell was for that one.
    if (form.elements.text.value && form.elements.cell.value !== cell.dataset.who) {
      form.reset();
      delete form.dataset.touched;
      form.querySelector('.fh-reads').hidden = true;
    }
    // Hers unless the line names somebody else.
    form.elements.person_id.value = cell.dataset.who;
    form.elements.cell.value = cell.dataset.who;
    // The click that comes here closes every other panel first.
    setTimeout(() => {
      pop.open = true;
      const day = pop.closest('.fh-week__col');
      const [from, column] = [pop.getBoundingClientRect(), day.getBoundingClientRect()];
      const [toTheRight, at, high] = [day.matches('.fh-week__col--left'), cell.getBoundingClientRect(), panel.offsetHeight];
      const under = at.bottom + high <= innerHeight - 8;
      const over = !under && at.top - high >= 60;
      const left = under || over ? (toTheRight ? column.left : column.right - panel.offsetWidth) : toTheRight ? column.right : column.left - panel.offsetWidth;
      Object.assign(panel.style, { margin: '0', right: 'auto', left: `${left - from.left}px`, top: `${(under ? at.bottom : over ? at.top - high : at.top) - from.top}px` });
      // At once, and not with the late "toggle": she may be typing already.
      form.elements.text.focus({ preventScroll: true });
    });
    pop.addEventListener('toggle', function back() {
      if (pop.open) return;
      pop.removeEventListener('toggle', back);
      Object.assign(panel.style, { margin: '', right: '', left: '', top: '' });
      if (form.elements.text.value.trim()) return;
      form.reset();
      // With one person chosen above, the day is about that one.
      form.elements.cell.value = form.dataset.who ?? '';
      delete form.dataset.touched;
    });
  });

  // In Dinners she goes on with something else: the message folds to its Undo, and what she opened
  // or tapped is clear of it. What a button there does has a message of its own.
  let pressing = false;
  function goOn(target) {
    const field = !toast.hidden && target.closest('#dinners :is(summary, input, textarea, label, [data-fh-fill])');
    if (!field) return;
    tuckToast();
    if (field.closest('#plan-form')) uncover();
    // Between press and release nothing moves, or the tap goes astray; and the panel is open a moment after it.
    else if (!pressing) setTimeout(() => {
      const box = (field.matches('summary') && field.parentElement.open ? field.parentElement : field).getBoundingClientRect();
      scrollClear(box, box.top - 60);
    }, 50);
  }
  addEventListener('pointerdown', () => { pressing = true; }, true);
  for (const name of ['pointerup', 'pointercancel']) addEventListener(name, () => { pressing = false; }, true);
  root.addEventListener('click', (event) => goOn(event.target));
  root.addEventListener('focusin', (event) => goOn(event.target));

  // A panel that opens under the message sends it away.
  root.addEventListener('click', (event) => {
    const pop = event.target.closest('.fh-pop > summary, [data-fh-add]') && !toast.hidden;
    if (!pop) return;
    // Once more when the page has scrolled to it.
    for (const wait of [50, 500]) setTimeout(() => {
      const panel = !toast.hidden && root.querySelector('.fh-pop[open] .fh-pop__body')?.getBoundingClientRect();
      const message = toast.getBoundingClientRect();
      if (panel && panel.bottom > message.top && panel.top < message.bottom && panel.right > message.left && panel.left < message.right) hideToast();
    }, wait);
  });
  // One question about a line and its answers. Each fills a field, as if she had chosen it there,
  // or does something at once: `choose` knows which. Drawn again only when it is another question.
  function drawAsk(ask, next, choose, field = null) {
    const same = JSON.stringify(next ?? null);
    if (same === (ask.dataset.asks ?? 'null')) return;
    ask.dataset.asks = same;
    const had = ask.contains(document.activeElement);
    ask.hidden = !next;
    ask.querySelector('p').textContent = next?.text ?? '';
    ask.querySelectorAll('button').forEach((button) => button.remove());
    for (const choice of next?.choices ?? []) {
      const button = document.createElement('button');
      Object.assign(button, { type: 'button', className: 'fh-btn', textContent: choice.label });
      button.addEventListener('click', () => choose(choice, button));
      ask.append(button);
    }
    if (had && !next) field?.focus();
  }
  async function readsLine(form) {
    const mine = ++readings;
    const { elements } = form;
    const line = elements.text.value.trim();
    const touched = hand(form);
    const reads = form.querySelector('.fh-reads');
    if (!line) {
      reads.hidden = true;
      forList(form, false);
      return;
    }
    const query = { text: line, day: elements.day.value, cell: elements.cell.value, touched: [...touched].join(' ') };
    for (const name of touched) query[name] = elements[name].value;
    const response = await fetch(`${api}/parse?${new URLSearchParams(query)}`).catch(() => null);
    const seen = response?.ok && await response.json();
    // Asked again meanwhile, or she chose something herself: that holds.
    if (!seen || mine !== readings) return;
    for (const name of ['kind', 'person_id', 'time', 'repeats']) if (!touched.has(name)) elements[name].value = seen[name];
    // On the shopping list, or a memory: none of the three.
    if (!touched.has('kind')) for (const radio of elements.kind) radio.checked = radio.value === seen.kind;
    forList(form, seen.kind === 'shopping', seen.near === 'shopping');
    reads.hidden = false;
    reads.querySelector('[data-says]').textContent = seen.says;
    const note = reads.querySelector('[data-note]');
    note.textContent = seen.hint?.trim() ?? '';
    note.hidden = !note.textContent;
    drawAsk(reads.querySelector('.fh-capture__ask'), seen.ask, async ({ op, set }, button) => {
      if (op) {
        if (!await act(op, button) || elements.text.value.trim() !== line) return;
        form.reset();
        delete form.dataset.touched;
        reads.hidden = true;
        form.closest('.fh-pop').open = false;
        return;
      }
      for (const [name, value] of Object.entries(set)) elements[name].value = value;
      form.dataset.touched = [...hand(form), ...Object.keys(set)].join(' ');
      elements.text.focus();
      readsLine(form);
    });
    // What it says pushes the button down: it stays on the screen.
    const over = form.querySelector('[type=submit]').getBoundingClientRect().bottom + 16 - innerHeight;
    if (over > 0) scrollBy({ top: Math.min(over, elements.text.getBoundingClientRect().top - 120), behavior: 'auto' });
  }
  root.addEventListener('input', (event) => {
    const form = event.target.closest('[data-fh-reads]');
    if (!form || event.target.name !== 'text') return;
    if (anotherLine(event.target) || !event.target.value.trim()) delete form.dataset.touched;
    clearTimeout(typing);
    typing = setTimeout(readsLine, 250, form);
  });
  root.addEventListener('change', (event) => {
    const form = event.target.closest('[data-fh-reads]');
    if (!form || event.target.name === 'text') return;
    form.dataset.touched = [...hand(form).add(event.target.name)].join(' ');
    readsLine(form);
  });
  root.addEventListener('formdata', (event) => {
    if (event.target.matches('[data-fh-reads]')) event.formData.set('touched', event.target.dataset.touched ?? '');
  });

  // ---- The capture box -------------------------------------------------------
  const capture = document.getElementById('fh-capture');
  // Empties it: line, photos and what is kept of them on this device.
  let clearCapture = () => {};
  if (capture) {
    const text = document.getElementById('fh-capture-text');
    const more = document.getElementById('fh-capture-more');
    const says = document.getElementById('fh-capture-says');
    const note = document.getElementById('fh-capture-note');
    const rows = document.getElementById('fh-capture-rows');
    const ask = document.getElementById('fh-capture-ask');
    const fields = ['person_id', 'date', 'ends_on', 'time', 'time_to', 'repeats', 'until_day'];
    // Who and when are read from the line. The fields for them stay closed until she wants to
    // change something, or something is missing.
    const change = document.getElementById('fh-capture-change');
    const box = document.getElementById('fh-capture-fields');
    const CHANGES = { dinner: ' the day', gift_idea: ' who it is for' };
    let changes = ' who or when';
    function openFields(open) {
      box.hidden = !open;
      change.setAttribute('aria-expanded', String(open));
      change.firstChild.data = open ? 'Hide' : 'Change';
      change.lastElementChild.textContent = open ? '' : changes;
    }
    // Hidden by her they stay so, whatever she types on.
    let folded = false;
    // Opened by the hub, because something was to be put right there: they go when it is.
    let shownToHer = false;
    change.addEventListener('click', () => {
      folded = !box.hidden;
      shownToHer = false;
      openFields(box.hidden);
    });
    // On a phone only the two kinds that a line of this kind is most often besides stand there,
    // the ones the server names for this line before all others, and the others are behind "More". They stay in reach of the keyboard and a screen reader,
    // and show themselves as soon as one of them has the focus.
    const kinds = document.getElementById('fh-capture-kinds');
    const moreKinds = document.getElementById('fh-capture-kinds-more');
    const NEAR = { todo: ['event', 'memory'], event: ['todo', 'memory'], dinner: ['event', 'shopping'], shopping: ['todo', 'dinner'], memory: ['todo', 'event'], gift_idea: ['todo', 'shopping'], note: ['todo', 'memory'] };
    function openKinds(open) {
      kinds.classList.toggle('fh-kinds--all', open);
      moreKinds.setAttribute('aria-expanded', String(open));
      moreKinds.textContent = open ? 'Less' : 'More';
    }
    moreKinds.addEventListener('click', () => openKinds(!kinds.classList.contains('fh-kinds--all')));
    kinds.addEventListener('focusin', (event) => { if (event.target.closest('.fh-kind--far')) openKinds(true); });
    // What she set by hand, and no longer follows the line.
    let touched = new Set();
    // What a line was with its photos, while those that came back without them are missing.
    let assumed = '';
    let asked = 0;
    let wait = 0;

    // Only the fields that belong to the chosen kind. `other` is what the line may be as well: it
    // is marked in the row of kinds.
    function showKind(kind, other = '', also = '') {
      // Several lines are each what they are.
      kinds.hidden = kind === 'lines';
      const near = [...new Set([other, also, ...(NEAR[kind] ?? NEAR.todo)])].filter((one) => one && one !== kind).slice(0, 2);
      for (const radio of capture.elements.kind) {
        radio.parentElement.classList.toggle('fh-kind--far', !near.includes(radio.value));
        radio.parentElement.classList.toggle('fh-kind--maybe', radio.value === other);
      }
      for (const el of capture.querySelectorAll('[data-for]')) {
        const by = el.dataset.fhWith;
        // The last day stands there because it has one, and stays while she changes it.
        const on = el.dataset.for.split(' ').includes(kind) && (!by || capture.elements[by].value !== '' || (touched.has(by) && el.contains(capture.elements[by])));
        el.hidden = !on;
        el.querySelectorAll('input, select').forEach((input) => { input.disabled = !on; });
      }
      change.hidden = ![...box.children].some((el) => !el.hidden);
      changes = CHANGES[kind] ?? ' who or when';
      openFields(!box.hidden);
    }

    const photos = document.getElementById('fh-capture-photos');

    // The line and what she set by hand: the server reads the rest from the line, the
    // same way for the preview and for the entry.
    // Whom a memory is about are several boxes, sent as "3,4".
    const people = () => [...capture.querySelectorAll('[name="person_ids[]"]')];
    function valueOf(name) {
      if (name === 'person_ids') return people().filter((box) => box.checked).map((box) => box.value).join();
      if (name === 'no_event' && !capture.elements.no_event.checked) return '';
      return capture.elements[name].value;
    }
    function setValue(name, value) {
      if (name === 'person_ids') people().forEach((box) => { box.checked = value.split(',').includes(box.value); });
      else if (name === 'no_event') Object.assign(capture.elements.no_event, { value, checked: Boolean(value) });
      else capture.elements[name].value = value;
    }
    const byHand = () => ({
      touched: [...touched].join(' '),
      ...Object.fromEntries([...touched].map((name) => [name, valueOf(name)])),
    });

    function showAsk(next) {
      drawAsk(ask, next, async ({ op, set, clears }, button) => {
        if (op) {
          const line = text.value;
          if (await act(op, button) && text.value === line) (clears ? clearCapture : read)();
          return;
        }
        for (const [name, value] of Object.entries(set)) {
          setValue(name, value);
          touched.add(name);
        }
        if (set.date) capture.elements.date.dataset.picked = '1';
        text.focus();
        read();
      }, text);
    }

    // A pasted list stays a list: its lines stand beside each other here, with a stroke between
    // them, and go to the server as lines.
    const STROKE = ' / ';
    let several = false;
    const lineNow = () => (several ? text.value.split(/\s\/\s/).map((one) => one.trim()).filter(Boolean).join('\n') : text.value.trim());
    function setLine(line) {
      several = line.includes('\n');
      text.maxLength = several ? 10000 : 1000;
      text.value = line.split('\n').join(STROKE);
    }
    // What each of them is, one row a line. What she leaves out goes from the field as well, so it
    // is not saved, and one that is left alone is an ordinary line.
    // `apart`: one line that holds several, as the lines it was read as.
    function showRows(seen = [], apart = '') {
      const at = [...rows.querySelectorAll('button')].indexOf(document.activeElement);
      rows.hidden = !seen.length;
      rows.replaceChildren(...seen.map(({ kind, says: reads, line, lines }) => {
        const row = document.createElement('li');
        const what = document.createElement('strong');
        const words = document.createElement('span');
        const button = document.createElement('button');
        what.textContent = kind;
        words.textContent = reads;
        Object.assign(button, { type: 'button', className: 'fh-btn', textContent: '×', title: 'Leave out' });
        button.setAttribute('aria-label', `Leave out: ${line}`);
        button.addEventListener('click', () => {
          // The places are those of the text that was read.
          if (more.dataset.line !== lineNow()) return;
          const left = (apart || lineNow()).split('\n').filter((_, i) => !lines.includes(i + 1));
          setLine(left.length > 1 ? left.join('\n') : (left[0] ?? '').replace(/^(?:[-*•]|\[[ xX]?\]|\d\d?[.)])\s+/, ''));
          read();
        });
        row.append(what, words, button);
        return row;
      }));
      if (apart) {
        const row = document.createElement('li');
        const button = Object.assign(document.createElement('button'), { type: 'button', className: 'fh-btn', textContent: 'No, it is one to-do' });
        button.addEventListener('click', () => {
          text.focus();
          [...capture.elements.kind].find((radio) => radio.value === 'todo').click();
        });
        row.append(button);
        rows.append(row);
      }
      if (at >= 0) (rows.querySelectorAll('button')[Math.min(at, seen.length - 1)] ?? text).focus();
    }
    text.addEventListener('paste', (event) => {
      const lines = (event.clipboardData?.getData('text/plain') ?? '').split(/[\r\n]+/).map((one) => one.replace(/\s\/\s/g, '/').trim()).filter(Boolean);
      if (lines.length < 2 || photos.files.length) return;
      event.preventDefault();
      const [before, after] = [text.value.slice(0, text.selectionStart), text.value.slice(text.selectionEnd)];
      setLine([before.trim(), ...lines, after.trim()].filter(Boolean).join('\n'));
      text.dispatchEvent(new Event('input', { bubbles: true }));
    });

    // The Monday of the week on screen, on the Week page.
    const weekShown = () => JSON.parse(document.getElementById('plan-form')?.dataset.fhArgs ?? '{}').week ?? '';

    async function read() {
      const line = lineNow();
      const turn = ++asked;
      const count = photos.files.length;
      // Photos can go without a word.
      text.required = !count;
      if (!line && !count) {
        more.hidden = true;
        remember();
        return;
      }
      const known = await daysOf(photos.files);
      const hand = byHand();
      if (assumed && !touched.has('kind')) Object.assign(hand, { kind: assumed, touched: `${hand.touched} kind` });
      const response = await fetch(`${api}/parse?${new URLSearchParams({ text: line, ...hand, photos: count || '', photo_days: known.join(), week: weekShown(), clock: clockNow() })}`).catch(() => null);
      const seen = response?.ok && await response.json();
      if (turn !== asked) return;
      if (!seen) {
        // What was read of the line before says nothing about this one.
        if (response) { more.hidden = true; showAsk(null); }
        return;
      }
      // A recipe is none of them.
      for (const radio of capture.elements.kind) radio.checked = radio.value === seen.kind;
      showAsk(seen.ask);
      for (const name of fields) {
        if (!touched.has(name)) capture.elements[name].value = seen[name];
      }
      if (!touched.has('person_ids')) setValue('person_ids', seen.person_ids);
      if (seen.kind === 'memory') showDay(photos, known, seen);
      showEvent(capture, seen);
      showRows(seen.rows, seen.apart);
      // What keeps no photo says "Choose To-do or Memory", and both are there.
      if (count) showKind(seen.kind, '', ['shopping', 'dinner'].includes(seen.kind) ? 'memory' : '');
      else showKind(seen.kind, seen.other, seen.near);
      rhythms(capture);
      // What she chose, a day or a rhythm that was not understood, and an event without a day:
      // those have to be seen. The day of photos is in the line, with where it is from.
      if (!folded && (seen.unread || (seen.kind === 'event' && !seen.date) || [...fields, 'person_ids'].some((name) => touched.has(name)))) {
        shownToHer ||= box.hidden;
        openFields(true);
      } else if (shownToHer && !box.contains(document.activeElement)) {
        shownToHer = false;
        openFields(false);
      }
      // Only a memory can do without words.
      const reads = line ? seen.says : seen.kind === 'memory' ? `${seen.says}. Add a few words if you like.` : 'Type a few words first.';
      if (says.textContent !== reads) says.textContent = reads;
      // The clock is hers, not the server's.
      const gone = ['todo', 'event'].includes(seen.kind) && !seen.repeats && seen.time && new Date(`${seen.date}T${seen.time}`) < new Date();
      seen.hint = [seen.hint, gone && 'That time is already past.'].filter(Boolean).join(' ');
      note.textContent = seen.hint;
      note.hidden = !seen.hint;
      more.dataset.line = line;
      more.dataset.photos = count;
      more.hidden = false;
      remember();
    }

    // The examples are for the first few lines. After that they only take room, and a
    // screen reader still has them as the description of the field.
    const LINES = 'fh-capture-lines';
    const linesSent = () => { try { return Number(localStorage.getItem(LINES)) || 0; } catch { return 0; } };
    const hideExamples = () => document.getElementById('fh-capture-hint').classList.toggle('fh-sr-only', linesSent() >= 5);

    // A line she has begun is there again when she comes back from another page, with what
    // she set by hand and its photos. Where these could not be kept it says so, and stays
    // what it was with them.
    const BEGUN = 'fh-capture-begun';
    const draft = document.getElementById('fh-capture-draft');
    let restored = null;
    function begun() {
      try { return JSON.parse(sessionStorage.getItem(BEGUN)); } catch { return null; }
    }
    function forget() {
      restored = null;
      draft.hidden = true;
      try { sessionStorage.removeItem(BEGUN); } catch { /* a browser that keeps nothing */ }
    }
    function remember() {
      const chosen = photos.files.length > 0;
      // They are chosen again: nothing is missing any more.
      if (chosen && restored?.photos) {
        restored = null;
        draft.hidden = true;
      }
      const missing = chosen || Boolean(restored?.photos);
      if (!text.value.trim() && !missing) {
        forget();
        return;
      }
      const was = chosen ? !more.hidden && capture.elements.kind.value : assumed;
      try {
        sessionStorage.setItem(BEGUN, JSON.stringify({ line: several ? lineNow() : text.value, hand: byHand(), was: was || '', photos: missing, at: restored?.at ?? Date.now() }));
      } catch { /* a browser that keeps nothing */ }
    }

    // The box as it is, and the way back to it, unless she is writing the next line.
    capture.taken = () => ({ line: lineNow(), hand: byHand(), files: [...photos.files] });
    capture.putBack = ({ line, hand, files = [] }) => {
      if (text.value || photos.files.length) return false;
      setLine(line);
      if (files.length) setPhotos(photos, files);
      touched = new Set(hand.touched.split(' ').filter(Boolean));
      for (const name of touched) setValue(name, hand[name]);
      if (touched.has('date')) capture.elements.date.dataset.picked = '1';
      remember();
      read();
      return true;
    };

    // The second tap of a double one finds an empty box, which is no mistake of hers.
    let cleared = 0;
    capture.addEventListener('click', (event) => {
      if (event.target.closest('[type=submit]') && text.required && !text.value.trim() && Date.now() - cleared < 1500) event.preventDefault();
    });

    clearCapture = () => {
      forget();
      try { localStorage.setItem(LINES, String(Math.min(linesSent() + 1, 5))); } catch { /* a browser that keeps nothing */ }
      clearTimeout(wait);
      asked++;
      touched = new Set();
      assumed = '';
      delete capture.elements.date.dataset.picked;
      capture.reset();
      setLine('');
      openKinds(false);
      text.required = true;
      cleared = Date.now();
      document.getElementById('fh-capture-date-from').textContent = '';
      folded = false;
      openFields(false);
      more.hidden = true;
      text.focus();
    };

    // Saved behind her back, so that the next line can be typed at once. With photos or a
    // video it goes the slow way, which tells how the upload is going.
    capture.later = () => {
      if ([...capture.querySelectorAll('[data-fh-photos]')].some((input) => input.files.length || films.has(input.id))) return false;
      const line = lineNow();
      if (!line) return true;
      const hand = byHand();
      clearCapture();
      say('Saving…', { stay: true });
      // Puts the line back, unless she is typing the next one.
      const again = () => capture.putBack({ line, hand });
      send({ op: { op: 'capture', text: line, clock: clockNow(), ...hand }, again,
        failed: (error) => (again() ? error.message : `Not saved: “${line}”. ${error.message}`) });
      return true;
    };
    // Whether the photos count is known once the line is read.
    capture.sync = async () => {
      if (more.hidden || more.dataset.line !== lineNow() || Number(more.dataset.photos) !== photos.files.length) await read();
    };
    // Another line typed over the one that came back: no word of it is left.
    const typedOver = () => restored?.line && !restored.line.includes(text.value.trim())
      && !restored.line.split(/\s+/).some((word) => word && text.value.includes(word));
    text.addEventListener('input', () => {
      if (!queue.length && !busy) tuckToast();
      const over = typedOver();
      assumed = '';
      // The next line starts afresh, without what she chose for the one she deleted.
      if (over || ((!text.value.trim() || anotherLine(text)) && !photos.files.length && touched.size)) {
        touched = new Set();
        delete capture.elements.date.dataset.picked;
        for (const name of ['kind', 'both', 'sure', ...fields]) capture.elements[name].value = '';
        capture.elements.no_event.checked = false;
      } else if (!text.value.trim()) {
        // Its photos stay, and are photos for the album again, about whom and of which day she chose.
        for (const name of ['kind', 'both', 'sure', ...fields]) {
          if (name === 'date' || (name === 'kind' && capture.elements.kind.value === 'memory') || !touched.delete(name)) continue;
          capture.elements[name].value = '';
        }
      }
      if (over) forget();
      if (!text.value.includes(STROKE)) several = false;
      remember();
      clearTimeout(wait);
      wait = setTimeout(read, 250);
    });
    capture.addEventListener('change', (event) => {
      const name = event.target.name.replace('[]', '');
      if (event.target === photos) {
        assumed = '';
        // She has said what it looks like, and now what it is.
        if (photos.files.length && !text.value) text.focus();
        read();
      }
      if (!name || name === 'text') return;
      touched.add(name);
      read();
    });
    // Files that were no pictures are out of the field again.
    capture.addEventListener('fh:sifted', read);
    // Photos first: the field is there all the time, only out of sight.
    document.getElementById('fh-capture-photo').addEventListener('click', () => photos.click());
    // As on the button of the full form. Otherwise the browser leaves the page for the file.
    for (const kind of ['dragover', 'drop']) {
      capture.addEventListener(kind, (event) => {
        if (!event.dataTransfer?.types.includes('Files')) return;
        event.preventDefault();
        if (kind === 'dragover') return;
        photos.files = event.dataTransfer.files;
        photos.dispatchEvent(new Event('change', { bubbles: true }));
      });
    }
    // What was read for the preview is what is sent, also from a field of another kind.
    capture.addEventListener('formdata', (event) => {
      for (const [name, value] of Object.entries(byHand())) if (name !== 'person_ids') event.formData.set(name, value);
    });
    capture.addEventListener('fh:saved', () => clearCapture());
    document.getElementById('fh-capture-discard').addEventListener('click', () => clearCapture());
    hideExamples();
    const left = begun();
    if (left?.line !== undefined && !text.value) {
      (async () => {
        const files = left.photos ? await keptFiles(photos) : [];
        if (text.value || photos.files.length) return;
        const missing = Boolean(left.photos) && !files.length;
        // Of photos without a line there is nothing left to show.
        if (missing && !left.line) {
          forget();
          return;
        }
        restored = { ...left, photos: missing };
        if (missing) assumed = left.was;
        capture.putBack({ ...left, files });
        tellDraft(draft, restored);
      })();
    } else if (!left) keepFiles(photos, []);
  }

  // For the page's other script, public/family-hub-read.js, which comes after this one.
  window.FamilyHub = { act, say, refresh, upload, uploaded, keepFiles, keptFiles, setPhotos, clearCapture: () => clearCapture() };

  sendEarlier();
})();
