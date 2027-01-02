/**
 * Google as the browser meets it: the script that signs her in, and the Tasks API with its lists and tasks in memory.
 * A new task is the first among its siblings there, unless `previous` names another one.
 */
import type { BrowserContext, Route } from '@playwright/test';

interface Task { id: string; title: string; list: string; parent: string | null }
type Answer = { status: number; reason?: string } | 'lost';

export const CLIENT_ID = '12-hub.apps.example.org';

export class FakeGoogle {
  lists: { id: string; title: string }[] = [{ id: 'list-1', title: 'My Tasks' }];
  tasks: Task[] = [];
  /** What the page asked Google for, in order: "script", "sign-in", "GET /users/@me/lists", "POST /lists/list-1/tasks". */
  asked: string[] = [];
  /** How the window ends: with access, closed, refused, without the permission, or not opened at all. */
  window: 'access' | 'closed' | 'refused' | 'unticked' | 'blocked' = 'access';
  /** Answers the nth attempt to add a task, from 1, in another way. */
  answers = new Map<number, Answer>();
  /** What the page gave to the script of Google. */
  wanted: Record<string, unknown>[] = [];
  private tries = 0;
  private tokens = 0;

  async visit(context: BrowserContext): Promise<void> {
    await context.exposeFunction('fakeGoogleWindow', (wanted: Record<string, unknown>) => {
      this.asked.push('sign-in');
      this.wanted.push(wanted);
      if (this.window === 'access') this.tokens += 1;
      return { how: this.window, token: `token-${this.tokens}` };
    });
    await context.route('https://accounts.google.com/**', (route) => {
      this.asked.push('script');
      return route.fulfill({ contentType: 'application/javascript', body: `(() => {
        const SCOPE = 'https://www.googleapis.com/auth/tasks';
        const oauth2 = {
          hasGrantedAllScopes: (answer, ...scopes) => scopes.every((scope) => answer.scope?.split(' ').includes(scope)),
          initTokenClient: ({ callback, error_callback, ...rest }) => ({
            requestAccessToken: () => window.fakeGoogleWindow(rest).then(({ how, token }) => {
              if (how === 'closed') error_callback({ type: 'popup_closed' });
              else if (how === 'blocked') error_callback({ type: 'popup_failed_to_open' });
              else if (how === 'refused') callback({ error: 'access_denied' });
              else callback({ access_token: token, expires_in: 3599, scope: how === 'unticked' ? '' : SCOPE });
            }),
          }),
        };
        window.google = { accounts: { oauth2 } };
      })();` });
    });
    await context.route('https://tasks.googleapis.com/**', (route) => this.answer(route));
  }

  private async answer(route: Route): Promise<void> {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname.replace('/tasks/v1', '');
    this.asked.push(`${request.method()} ${path}`);
    const headers = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization,content-type', 'Access-Control-Allow-Methods': 'GET,POST' };
    const say = (status: number, json: unknown) => route.fulfill({ status, headers, json });
    const refuse = (status: number, reason = '') => say(status, { error: { code: status, errors: [{ reason }] } });
    if (request.headers().authorization !== `Bearer token-${this.tokens}`) return refuse(401, 'authError');
    if (path === '/users/@me/lists') {
      if (request.method() === 'GET') return say(200, { items: this.lists });
      const list = { id: `list-${this.lists.length + 1}`, title: request.postDataJSON().title };
      this.lists.push(list);
      return say(200, list);
    }
    const answer = this.answers.get(this.tries += 1);
    if (answer === 'lost') return route.abort('connectionreset');
    if (answer) return refuse(answer.status, answer.reason);
    const [, , list] = path.split('/');
    const parent = url.searchParams.get('parent');
    const task = { id: `task-${this.tasks.length + 1}`, title: request.postDataJSON().title, list, parent };
    const before = this.tasks.findIndex(({ id }) => id === url.searchParams.get('previous'));
    if (url.searchParams.has('previous') && this.tasks[before]?.parent !== parent) return refuse(400, 'invalid');
    this.tasks.splice(before + 1, 0, task);
    return say(200, task);
  }

  /** Access ends, as it does after an hour. */
  expire(): void { this.tokens += 1; }

  /** What somebody sees in this list: each task, and what is below it. */
  shown(title: string): Record<string, string[]>[] {
    const list = this.lists.find((one) => one.title === title);
    const below = (parent: string | null) => this.tasks.filter((task) => task.list === list?.id && task.parent === parent);
    return below(null).map((task) => ({ [task.title]: below(task.id).map((one) => one.title) }));
  }
}
