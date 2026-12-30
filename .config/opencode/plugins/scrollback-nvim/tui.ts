import { execFileSync, spawn } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { writeFile } from 'node:fs/promises';
import { homedir, tmpdir } from 'node:os';
import { isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { Plugin } from '@opencode/plugin/tui';
import { formatTranscript } from './format';

const renderScript = fileURLToPath(new URL('./render.lua', import.meta.url));
const home = homedir();

function procComm(pid: number): string | undefined {
  try {
    return readFileSync(`/proc/${pid}/comm`, 'utf8').trim();
  } catch {
    return undefined;
  }
}

function procParent(pid: number): number | undefined {
  try {
    const stat = readFileSync(`/proc/${pid}/stat`, 'utf8');
    return Number(stat.slice(stat.lastIndexOf(')') + 2).split(' ')[1]);
  } catch {
    return undefined;
  }
}

function kittyAncestor(start: number): number | undefined {
  let pid = start;
  for (let depth = 0; depth < 32 && pid > 1; depth++) {
    if (procComm(pid) === 'kitty') return pid;
    const parent = procParent(pid);
    if (!parent || parent === pid) break;
    pid = parent;
  }
  return undefined;
}

function liveKittyPids(): number[] {
  try {
    return readdirSync('/proc')
      .filter((name) => /^\d+$/.test(name))
      .map(Number)
      .filter((pid) => procComm(pid) === 'kitty');
  } catch {
    return [];
  }
}

function tmuxKittyPid(): number | undefined {
  if (!process.env.TMUX || !process.env.TMUX_PANE) return undefined;
  try {
    const out = execFileSync('tmux', ['list-clients', '-F', '#{client_pid}|#{pane_id}'], {
      encoding: 'utf8',
      timeout: 1500,
      stdio: ['ignore', 'pipe', 'ignore'],
    });
    for (const line of out.split('\n')) {
      const [pid, pane] = line.trim().split('|');
      if (pane !== process.env.TMUX_PANE) continue;
      const kitty = kittyAncestor(Number(pid));
      if (kitty) return kitty;
    }
  } catch {}
  return undefined;
}

function parseListenOn(path: string, seen = new Set<string>()): string | undefined {
  if (seen.has(path)) return undefined;
  seen.add(path);
  let lines: string[];
  try {
    lines = readFileSync(path, 'utf8').split('\n');
  } catch {
    return undefined;
  }
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith('#')) continue;
    const match = /^(\S+)\s+(.+)$/.exec(trimmed);
    if (!match) continue;
    const [, key, rest] = match;
    if (key === 'listen_on') return rest.trim().replace(/^['"]|['"]$/g, '');
    if (key === 'include') {
      let include = rest.trim().replace(/^['"]|['"]$/g, '');
      if (include.startsWith('~')) include = home + include.slice(1);
      else if (!isAbsolute(include)) include = join(path, '..', include);
      const found = parseListenOn(include, seen);
      if (found) return found;
    }
  }
  return undefined;
}

function expandListenOn(spec: string, pid: number): string {
  let expanded = spec.replace(/\$\{(\w+)\}|\$(\w+)/g, (_, a, b) => process.env[a ?? b] ?? '');
  if (expanded.startsWith('unix:') && !expanded.includes('{kitty_pid}')) {
    expanded += '-{kitty_pid}';
  }
  expanded = expanded.replaceAll('{kitty_pid}', String(pid));
  if (expanded.startsWith('unix:')) {
    let path = expanded.slice(5);
    if (!path.startsWith('@')) {
      if (path.startsWith('~')) path = home + path.slice(1);
      else if (!isAbsolute(path)) path = join(tmpdir(), path);
      expanded = `unix:${path}`;
    }
  }
  return expanded;
}

function kittyTargets(): Array<string | undefined> {
  const pids: number[] = [];
  const addPid = (pid: number | undefined) => {
    if (!pid || !Number.isFinite(pid) || pids.includes(pid)) return;
    if (procComm(pid) === 'kitty') pids.push(pid);
  };
  addPid(tmuxKittyPid());
  addPid(kittyAncestor(process.pid));
  addPid(Number(process.env.KITTY_PID));
  for (const pid of liveKittyPids()) addPid(pid);

  const targets: Array<string | undefined> = [];
  const addTarget = (target: string | undefined) => {
    if (target && !targets.includes(target)) targets.push(target);
  };
  const configured = parseListenOn(join(home, '.config/kitty/kitty.conf'));
  for (const pid of pids) {
    if (configured) addTarget(expandListenOn(configured, pid));
    addTarget(`unix:@mykitty-${pid}`);
  }
  addTarget(process.env.KITTY_LISTEN_ON);
  return targets;
}

async function fetchTranscript(ctx: any, sessionID: string) {
  const client = ctx.client;
  let result: any;
  if (typeof client?.session?.export === 'function') {
    result = await client.session.export({ sessionID });
  } else if (typeof client?.experimental?.session?.export === 'function') {
    result = await client.experimental.session.export({ sessionID });
  }

  const data = result?.info && Array.isArray(result.messages) ? result : result?.data;
  if (data?.info && Array.isArray(data.messages)) return data;

  // Fallback for clients without the export endpoint.
  await ctx.data.session.message.sync(sessionID);
  const info = ctx.data.session.get(sessionID);
  const messages = ctx.data.session.message.list(sessionID);
  if (!info || !Array.isArray(messages)) throw new Error('No session messages found');
  return { info, messages };
}

function launchWithTarget(target: string | undefined, cwd: string, file: string): Promise<void> {
  const args = ['@'];
  if (target) args.push('--to', target);
  args.push(
    'launch',
    '--type=overlay',
    '--cwd',
    cwd,
    '--env',
    `OPENCODE_SCROLLBACK_RENDER=${renderScript}`,
    '--env',
    `OPENCODE_SCROLLBACK_PAYLOAD=${file}`,
    'nvim',
    '-c',
    'setlocal buftype=nofile',
    '-c',
    'setlocal signcolumn=no',
    '-c',
    'setlocal foldcolumn=0',
    '-c',
    'lua dofile(os.getenv("OPENCODE_SCROLLBACK_RENDER"))',
  );

  return new Promise((resolve, reject) => {
    const child = spawn('kitten', args, {
      stdio: ['ignore', 'ignore', 'pipe'],
      env: process.env,
    });
    let stderr = '';
    child.stderr?.on('data', (chunk) => {
      stderr += chunk.toString();
    });
    child.on('error', reject);
    child.on('close', (code) => {
      if (code === 0) resolve();
      else reject(new Error(stderr.trim() || `kitten exited with code ${code}`));
    });
  });
}

async function launchOverlay(cwd: string, file: string): Promise<void> {
  const targets = kittyTargets();
  if (!targets.length) targets.push(undefined);
  let lastError: unknown;
  for (const target of targets) {
    try {
      await launchWithTarget(target, cwd, file);
      return;
    } catch (error) {
      lastError = error;
    }
  }
  throw lastError instanceof Error ? lastError : new Error(String(lastError ?? 'No kitty instance found'));
}

export default Plugin.define({
  id: 'scrollback.nvim',
  setup(ctx) {
    ctx.keymap.layer(() => ({
      mode: 'global',
      commands: [
        {
          id: 'scrollback.nvim.open',
          title: 'Open scrollback in nvim',
          group: 'Session',
          bind: 'ctrl+alt+h',
          palette: true,
          slash: { name: 'scrollback' },
          run: async () => {
            const route = ctx.ui.router.current();
            if (route.type !== 'session') {
              ctx.ui.toast.show({
                title: 'Scrollback',
                message: 'Open a session first',
                variant: 'error',
              });
              return;
            }

            try {
              const { info, messages } = await fetchTranscript(ctx, route.sessionID);
              const transcript = formatTranscript(info, messages);
              const file = join(tmpdir(), `opencode-scrollback-${route.sessionID}`);
              await writeFile(file, JSON.stringify(transcript), 'utf8');

              const directory =
                ctx.location?.directory ?? ctx.data.location.default()?.directory ?? process.cwd();
              await launchOverlay(directory, file);
            } catch (error) {
              ctx.ui.toast.show({
                title: 'Scrollback',
                message: error instanceof Error ? error.message : String(error),
                variant: 'error',
              });
            }
          },
        },
      ],
      bindings: ['scrollback.nvim.open'],
    }));
  },
});
