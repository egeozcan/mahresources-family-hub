// The controls of the create and edit forms of mahresources. src/32-editors.lua says which there are and gives each
// what only the server knows; here each is built from that and the value, and hands back the same kind of value.
//
// Two rules hold for all of them. Opening a form changes nothing: a value is handed back only when somebody has
// changed it. And a value that a control cannot read stands there as text until somebody chooses something else.
(() => {
  const sdk = window.MahMetaEditors;
  if (!sdk || sdk.get('plugin:family-hub:day')) return;

  // ---- What they share ------------------------------------------------------

  function h(tag, props = {}, ...children) {
    const el = document.createElement(tag);
    for (const [key, value] of Object.entries(props)) {
      if (value === undefined || value === null || value === false) continue;
      if (key === 'on') for (const [name, fn] of Object.entries(value)) el.addEventListener(name, fn);
      else if (key in el && !key.startsWith('aria') && key !== 'list' && key !== 'form') el[key] = value;
      else el.setAttribute(key, value === true ? '' : value);
    }
    el.append(...children.filter((child) => child !== null && child !== undefined));
    return el;
  }
  const button = (text, on, props = {}) => h('button', { type: 'button', className: 'fh-ed__btn', textContent: text, on: { click: on }, ...props });
  const press = (el, on) => el.setAttribute('aria-pressed', on ? 'true' : 'false');
  // An input that belongs to no form: it is not sent along with it, and Enter in it does not save.
  const APART = { form: 'fh-ed-none' };

  // Days are counted as days: in UTC, where each has 24 hours.
  const DAY = /^\d{4}-\d{2}-\d{2}$/;
  const at = (iso) => new Date(`${iso}T00:00:00Z`);
  function isDay(iso) {
    return DAY.test(iso) && !Number.isNaN(at(iso).getTime()) && at(iso).toISOString().slice(0, 10) === iso;
  }
  function plus(iso, days) {
    const day = at(iso);
    day.setUTCDate(day.getUTCDate() + days);
    return day.toISOString().slice(0, 10);
  }
  const say = (iso, how) => at(iso).toLocaleDateString('en-GB', { timeZone: 'UTC', ...how });
  const long = (iso) => say(iso, { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' });

  const isText = (value) => typeof value === 'string' && value.trim() !== '';
  const isEmpty = (value) => value === undefined || value === null || value === '' || (Array.isArray(value) && value.length === 0);
  const asText = (value) => (typeof value === 'string' ? value : JSON.stringify(value));

  // Registers a control. `build(tools)` puts it into tools.box and returns { show(value, meta), check?(), focus? }.
  // `show` draws it for a value, and is called again when the value or another field is changed elsewhere.
  function control(type, build) {
    sdk.register(`plugin:family-hub:${type}`, {
      mount(root, ctx) {
        const box = root.querySelector('.fh-ed');
        const hint = root.querySelector('.fh-ed__hint');
        const kept = h('p', { className: 'fh-ed__kept', hidden: true });
        const state = { value: ctx.value, meta: ctx.meta };
        const tools = {
          box, ctx,
          data: box.dataset.fh ? JSON.parse(box.dataset.fh) : {},
          // What names and explains the field, for the input that is its main one.
          named: { 'aria-labelledby': ctx.labelId || null, 'aria-describedby': hint?.id ?? null },
          value: () => state.value,
          meta: () => state.meta,
          set(value) {
            state.value = isEmpty(value) ? undefined : value;
            ctx.setValue(state.value);
            kept.hidden = true;
            made.show(state.value, state.meta);
          },
          // A value this control cannot read.
          keep(value) {
            kept.textContent = isEmpty(value) ? '' : `It says “${asText(value)}”, which stays until you choose something else.`;
            kept.hidden = isEmpty(value);
          },
        };
        const made = build(tools);
        box.append(kept);
        made.show(state.value, state.meta);
        if (ctx.readOnly) for (const el of box.querySelectorAll('input, textarea, button')) el.disabled = true;
        return {
          update(next) {
            state.meta = next.meta;
            if (next.changed?.value) state.value = next.value;
            if (next.changed?.value || next.changed?.meta) made.show(state.value, state.meta);
          },
          validate(value) {
            const wrong = made.check?.();
            const most = ctx.schema?.maxLength;
            if (!wrong && most && typeof value === 'string' && value.length > most && value !== ctx.value) return `This is too long: ${value.length} characters, and ${most} fit.`;
            return wrong || null;
          },
          focus: () => (box.querySelector('input:checked') ?? box.querySelector('input, textarea, button'))?.focus(),
        };
      },
    });
  }

  // ---- A day ----------------------------------------------------------------

  control('day', ({ box, data, named, set, keep }) => {
    const { today } = data;
    const quick = [
      ['Today', today],
      ['Tomorrow', plus(today, 1)],
      ['Saturday', plus(today, (6 - at(today).getUTCDay() + 7) % 7 || 7)],
      ['In a week', plus(today, 7)],
    ];
    const input = h('input', { type: 'date', className: 'fh-ed__input', on: { change: () => { if (!input.validity.badInput) set(input.value); } }, ...named });
    const weekday = h('span', { className: 'fh-ed__note' });
    const buttons = quick.map(([label, iso]) => button(label, () => set(input.value === iso ? '' : iso), { title: long(iso) }));
    box.append(h('div', { className: 'fh-ed__line' }, input, weekday), h('div', { className: 'fh-ed__line', role: 'group', 'aria-label': 'Quick choice' }, ...buttons));
    return {
      show(value) {
        const day = isText(value) && isDay(value) ? value : '';
        keep(day ? '' : value);
        // (Not while it is being typed: the browser would begin anew.)
        if (input.value !== day) input.value = day;
        weekday.textContent = day ? say(day, { weekday: 'long' }) : '';
        quick.forEach(([, iso], i) => press(buttons[i], iso === day));
      },
      check: () => (input.validity.badInput ? 'This is not a whole date yet.' : null),
    };
  });

  // ---- A time ---------------------------------------------------------------

  const CLOCK = /^([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?$/;
  const clock = (value) => {
    const found = isText(value) ? CLOCK.exec(value.trim()) : null;
    return found ? `${found[1].padStart(2, '0')}:${found[2]}` : '';
  };

  control('clock', ({ box, ctx, named, set, keep }) => {
    const ends = ctx.fieldPath === 'time_to';
    const input = h('input', { type: 'time', className: 'fh-ed__input', on: { change: () => { if (!input.validity.badInput) set(input.value.slice(0, 5)); } }, ...named });
    const none = button('No time', () => { set(''); input.focus(); });
    const note = h('span', { className: 'fh-ed__note', 'aria-live': 'polite' });
    box.append(h('div', { className: 'fh-ed__line' }, input, none, note));
    return {
      show(value, meta) {
        const time = clock(value);
        keep(time ? '' : value);
        if (input.value !== time) input.value = time;
        none.hidden = isEmpty(value);
        const from = ends ? clock(meta?.time) : '';
        note.textContent = time && from && time <= from ? 'Ends on the next day.' : '';
      },
      check: () => (input.validity.badInput ? 'This is not a whole time yet.' : null),
    };
  });

  // ---- People ---------------------------------------------------------------

  // "Mira, Jonas", "all of us" or "in turns with Mira, Jonas", as the hub writes and reads them (src/13-rules.lua).
  control('people', ({ box, ctx, data, named, set, keep, meta }) => {
    const names = data.home;
    const trip = data.of === 'trip';
    const key = (name) => name.toLowerCase();
    let state = { all: false, turns: false, chosen: [], other: '' };

    function read(value) {
      const text = isText(value) ? value.trim() : '';
      const turns = text.startsWith(data.turns);
      const parts = (turns ? text.slice(data.turns.length) : text).split(/[,;&/]+/).map((part) => part.trim()).filter(Boolean);
      const chosen = [];
      const other = [];
      for (const part of parts) {
        const name = names.find((one) => key(one) === key(part));
        if (name && !chosen.includes(name)) chosen.push(name);
        else other.push(part);
      }
      return text === data.everybody ? { all: true, turns: false, chosen: [], other: '' } : { all: false, turns, chosen, other: other.join(', ') };
    }
    const everyone = () => [...state.chosen, ...state.other.split(',').map((part) => part.trim()).filter(Boolean)];
    function write() {
      if (state.all) return data.everybody;
      const list = everyone();
      return list.length ? (state.turns ? data.turns : '') + list.join(', ') : '';
    }
    // Whether its own text field is being typed in: then that is left as it is.
    let typing = false;
    const change = (next) => { state = { ...state, ...next }; set(write()); };

    const buttons = names.map((name) => button(name, () => {
      change({ all: false, chosen: state.chosen.includes(name) ? state.chosen.filter((one) => one !== name) : [...state.chosen, name] });
    }));
    const all = trip ? null : button('All of us', () => change({ all: !state.all, turns: false, chosen: [], other: '' }));
    const listId = `${ctx.editorId}-names`;
    const other = h('input', {
      type: 'text', className: 'fh-ed__input fh-ed__input--wide', autocomplete: 'off', list: listId, placeholder: 'Somebody else',
      'aria-label': `${ctx.fieldLabel}: somebody else`, 'aria-describedby': named['aria-describedby'],
      on: { input: () => { typing = true; change({ all: false, other: other.value }); typing = false; } },
    });
    const turns = h('input', { type: 'checkbox', on: { change: () => change({ turns: turns.checked }) } });
    const turnsLine = h('label', { className: 'fh-ed__check' }, turns, 'They take turns');
    const order = h('span', { className: 'fh-ed__note', 'aria-live': 'polite' });
    box.append(
      h('div', { className: 'fh-ed__line' }, ...buttons, all),
      h('div', { className: 'fh-ed__line' }, other, h('datalist', { id: listId }, ...data.all.filter((name) => !names.includes(name)).map((name) => h('option', { value: name })))),
      h('div', { className: 'fh-ed__line' }, turnsLine, order),
    );

    return {
      show(value) {
        // (What is being typed is not taken apart while it is half a name.)
        if (!typing) {
          state = read(value);
          if (other.value !== state.other) other.value = state.other;
        }
        keep(isEmpty(value) || typeof value === 'string' ? '' : value);
        names.forEach((name, i) => press(buttons[i], state.chosen.includes(name)));
        if (all) press(all, state.all);
        const list = everyone();
        turns.checked = state.turns;
        // Turns are for what comes again, and for more than one.
        turnsLine.hidden = !(state.turns || (!trip && list.length > 0 && !isEmpty(meta()?.repeats)));
        order.textContent = !state.turns ? ''
          : data.of === 'event' ? (list.length > 1 ? `${list.join(', then ')}.` : 'Choose two or more.')
          : `Whoever does it now, then ${list.join(', then ')}.`;
      },
      check: () => (state.turns && data.of === 'event' && everyone().length < 2 && write() !== ctx.value ? 'Turns need two people or more. Choose another one, or untick “They take turns”.' : null),
    };
  });

  // ---- Several days ---------------------------------------------------------

  control('days', ({ box, ctx, data, named, set, value, keep }) => {
    const parts = () => (isText(value()) ? value().split(',').map((part) => part.trim()).filter(Boolean) : []);
    const list = h('ul', { className: 'fh-ed__chips' });
    const said = h('span', { className: 'fh-ed__note', role: 'status' });
    const input = h('input', {
      type: 'date', className: 'fh-ed__input', ...APART, ...named,
      on: {
        keydown: (event) => { if (event.key === 'Enter') { event.preventDefault(); add(); } },
        // A day that was typed counts, whether or not Add was pressed.
        blur: () => add(),
      },
    });
    const plusButton = button('Add', () => { add(); input.focus(); }, { 'aria-label': `Add a day to ${ctx.fieldLabel}` });

    function add() {
      const day = input.value;
      // (While a year is typed, it is the year 2 for a moment.)
      if (!isDay(day) || day < '1900') return;
      input.value = '';
      const have = parts();
      if (have.includes(day)) { said.textContent = `${long(day)} is there already.`; return; }
      // Days in their order, and what is no day where it was, in front.
      set([...have.filter((one) => !isDay(one)), ...[...have.filter(isDay), day].sort()].join(', '));
      said.textContent = `${long(day)} added.`;
    }
    function take(i) {
      const have = parts();
      const [gone] = have.splice(i, 1);
      set(have.join(', '));
      said.textContent = `${isDay(gone) ? long(gone) : gone} taken out.`;
      const rest = list.querySelectorAll('button');
      (rest[Math.min(i, rest.length - 1)] ?? input).focus();
    }
    box.append(list, h('div', { className: 'fh-ed__line' }, input, plusButton, said));
    return {
      show(now) {
        keep(isEmpty(now) || typeof now === 'string' ? '' : now);
        const have = parts();
        list.hidden = have.length === 0;
        list.replaceChildren(...have.map((one, i) => {
          const text = isDay(one) ? long(one) : one;
          return h('li', { className: isDay(one) && one < data.today ? 'fh-ed__chip fh-ed__chip--past' : 'fh-ed__chip' }, text,
            button('×', () => take(i), { className: 'fh-ed__x', 'aria-label': `Take out ${text}` }));
        }));
      },
    };
  });

  // ---- Weekdays -------------------------------------------------------------

  control('weekdays', ({ box, ctx, named, set, value, keep }) => {
    const options = (ctx.schema?.items?.oneOf ?? []).map((one) => [one.const, one.title]);
    const have = () => (Array.isArray(value()) ? value() : []);
    const buttons = options.map(([day, title]) => button(title.slice(0, 3), () => {
      const now = have().includes(day) ? have().filter((one) => one !== day) : [...have(), day];
      // In the order of the week, and what is no weekday stays behind them.
      set([...options.map(([one]) => one).filter((one) => now.includes(one)), ...now.filter((one) => !options.some(([known]) => known === one))]);
    }, { 'aria-label': title, 'aria-describedby': named['aria-describedby'] }));
    box.append(h('div', { className: 'fh-ed__line fh-ed__line--tight' }, ...buttons));
    return {
      show(now) {
        keep(isEmpty(now) || Array.isArray(now) ? '' : now);
        options.forEach(([day], i) => press(buttons[i], have().includes(day)));
      },
    };
  });

  // ---- Stars ----------------------------------------------------------------

  control('stars', ({ box, ctx, named, set, keep }) => {
    const radio = (stars, text, label) => {
      const input = h('input', {
        type: 'radio', name: `${ctx.editorId}-stars`, value: String(stars), className: 'fh-ed__radio', ...APART,
        'aria-label': label, 'aria-describedby': named['aria-describedby'], on: { change: () => set(stars || '') },
      });
      return { stars, input, label: h('label', { className: stars ? 'fh-ed__star' : 'fh-ed__star fh-ed__star--none' }, input, h('span', { 'aria-hidden': 'true', textContent: text })) };
    };
    const all = [1, 2, 3, 4, 5].map((n) => radio(n, '★', n === 1 ? '1 star' : `${n} stars`)).concat(radio(0, 'None', 'No stars'));
    box.append(h('div', { className: 'fh-ed__line fh-ed__line--tight', role: 'radiogroup', 'aria-labelledby': ctx.labelId || null }, ...all.map((one) => one.label)));
    return {
      show(value) {
        const stars = Number.isInteger(value) && value >= 1 && value <= 5 ? value : 0;
        keep(stars ? '' : value);
        for (const one of all) {
          one.input.checked = one.stars === stars && (stars > 0 || isEmpty(value));
          one.label.classList.toggle('fh-ed__star--on', one.stars > 0 && one.stars <= stars);
        }
      },
    };
  });

  // ---- One thing on each line -------------------------------------------------

  control('lines', ({ box, named, set, keep }) => {
    const split = (text) => text.split(/[;\n]/).map((line) => line.trim()).filter(Boolean);
    let typing = false;
    const fit = () => { area.rows = Math.min(10, Math.max(2, area.value.split('\n').length + 1)); };
    const area = h('textarea', {
      className: 'fh-ed__input fh-ed__input--wide', ...named,
      on: { input: () => { typing = true; set(split(area.value).join('; ')); typing = false; } },
    });
    box.append(area, h('p', { className: 'fh-ed__hint', textContent: 'One on each line.' }));
    return {
      show(value) {
        keep(isEmpty(value) || typeof value === 'string' ? '' : value);
        // (What is being typed stays as it is, or a new line would be gone at once.)
        if (!typing) area.value = isText(value) ? split(value).join('\n') : '';
        fit();
      },
    };
  });
})();
