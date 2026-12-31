/**
 * What every state of a page has to be: nothing to scroll sideways on a phone, on a desk and at twice the size, targets
 * of 44 px on the phone, and nothing serious for axe. With SHOTS=<folder> it leaves a picture of each as well.
 */
import { expect, Page } from '@playwright/test';
import AxeBuilder from '@axe-core/playwright';
import { Client } from './hub';

const SIZES = { phone: { width: 390, height: 844 }, desk: { width: 1280, height: 900 }, zoomed: { width: 640, height: 450 } };

/** `within` is the part whose targets are measured; the rest of the page has its own specs. */
export async function checkState(page: Page, name: string, within = '#fh-live'): Promise<void> {
  const before = page.viewportSize();
  for (const [size, viewport] of Object.entries(SIZES)) {
    await page.setViewportSize(viewport);
    await page.waitForTimeout(150);
    const { wide, too } = await page.evaluate(() => {
      const width = document.documentElement.clientWidth;
      const over = [...document.querySelectorAll('.fh-hub *')].filter((el) => (el as HTMLElement).checkVisibility() && el.getBoundingClientRect().right > width + 1 && !el.closest('.fh-strip, .fh-people-filter, .fh-sr-only'));
      return { wide: document.documentElement.scrollWidth - width, too: over.slice(0, 5).map((el) => `${el.tagName}.${el.className}#${el.id}`) };
    });
    expect(wide, `${name}, ${size}: scrolls sideways because of ${too.join(' | ')}`).toBeLessThanOrEqual(0);
    if (process.env.SHOTS) {
      await page.screenshot({ path: `${process.env.SHOTS}/${name}-${size}.png`, fullPage: size !== 'zoomed' });
    }
    if (size === 'phone') {
      const small = await page.evaluate((part) => [...document.querySelectorAll(`${part} :is(button, summary, select, textarea, input:not([type=hidden]), a.fh-btn, label.fh-btn, label.fh-check)`)]
        .filter((el) => (el as HTMLElement).checkVisibility({ opacityProperty: true, visibilityProperty: true }) && !el.closest('label.fh-check, .fh-sr-only') && !el.matches('.fh-file__input'))
        .map((el) => ({ el, box: el.getBoundingClientRect() })).filter(({ box }) => box.width > 0 && (box.height < 43.5 || box.width < 43.5))
        .map(({ el, box }) => `${el.tagName}#${el.id} "${el.textContent?.trim().slice(0, 40)}" ${Math.round(box.width)}x${Math.round(box.height)}`), within);
      expect(small, `${name}: targets that are too small`).toEqual([]);
      // The targets were measured just now, and more strictly; axe counts as small what lies under a bar that floats as well.
      const { violations } = await new AxeBuilder({ page }).include('.fh-hub').disableRules(['target-size']).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa']).analyze();
      const serious = violations.filter((v) => v.impact === 'serious' || v.impact === 'critical');
      expect(serious.map((v) => `${v.id}: ${v.nodes.slice(0, 3).map((n) => n.target.join(' ')).join(' | ')}`), name).toEqual([]);
    }
  }
  if (before) await page.setViewportSize(before);
}

/** A photo of a recipe in handwriting, or of nothing much: a PNG drawn in the page. */
export async function photoOf(page: Page, lines: string[], name = 'IMG_1.png'): Promise<{ name: string; mimeType: string; buffer: Buffer }> {
  const url = await page.evaluate((words) => {
    const canvas = Object.assign(document.createElement('canvas'), { width: 900, height: 1200 });
    const at = canvas.getContext('2d')!;
    at.fillStyle = '#f6ecd2';
    at.fillRect(0, 0, 900, 1200);
    at.fillStyle = '#3b3a6b';
    words.forEach((line, i) => {
      at.font = `italic ${i ? 44 : 64}px serif`;
      at.fillText(line, 70, 130 + i * 78);
    });
    return canvas.toDataURL('image/png');
  }, lines);
  return { name, mimeType: 'image/png', buffer: Buffer.from(url.split(',')[1], 'base64') };
}

/** A PDF of one page with one line. */
export function pdfOf(line: string, name = 'recipe.pdf'): { name: string; mimeType: string; buffer: Buffer } {
  const parts = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Contents 4 0 R/Resources<</Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>>>>>>>',
    ((text) => `<</Length ${text.length}>>stream\n${text}\nendstream`)(`BT /F1 18 Tf 20 250 Td (${line}) Tj ET`)];
  let out = '%PDF-1.4\n';
  const at = parts.map((part, i) => {
    const start = out.length;
    out += `${i + 1} 0 obj${part}endobj\n`;
    return start;
  });
  const xref = out.length;
  out += `xref\n0 5\n0000000000 65535 f \n${at.map((n) => `${String(n).padStart(10, '0')} 00000 n \n`).join('')}trailer<</Size 5/Root 1 0 R>>\nstartxref\n${xref}\n%%EOF`;
  return { name, mimeType: 'application/pdf', buffer: Buffer.from(out) };
}

/** Puts such a file into the library. */
export async function uploadFile(client: Client, file: { name: string; mimeType: string; buffer: Buffer }): Promise<number> {
  const res = await client.ctx.post('/v1/resource', { multipart: { resource: file, Name: file.name }, headers: { 'X-CSRF-Token': client.csrf, Accept: 'application/json' } });
  if (!res.ok()) throw new Error(`uploading ${file.name} failed: ${res.status()} ${await res.text()}`);
  const made = await res.json();
  return (Array.isArray(made) ? made[0] : made).ID;
}
