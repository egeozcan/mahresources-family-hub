// The browser half of reading with AI: letters, cards and receipts, and recipes, shopping and
// dinners from them. It is loaded after family-hub.js, by pages that show one of these buttons or
// something that was read (env.reads in src/35-ui.lua). What goes to an AI, and when, is the
// host's window; this file starts it with mahAgent.run and shows what came back.
(() => {
  const hub = window.FamilyHub;
  if (!hub) return;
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
})();
