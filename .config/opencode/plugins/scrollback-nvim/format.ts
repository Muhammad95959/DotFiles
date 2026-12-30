type Style = {
  fg?: string;
  bg?: string;
  bold?: boolean;
  italic?: boolean;
  underline?: boolean;
};

export type Segment = Style & { text: string };
export type Line = { segments: Segment[]; cont?: Segment[]; bg?: string };
export type Transcript = { lines: Line[] };

const C = {
  text: 'cdd6f4',
  muted: 'a9a9a9',
  accent: 'ffb8ec',
  blockBg: '25243b',
  thoughtBorder: '222239',
  warning: 'a59578',
  code: '5fff52',
  bullet: '84b3ff',
  removed: 'ff7b85',
  error: 'ff7b85',
};

function sanitizeText(text: string): string {
  const stripped = text
    .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\x1b\][^\x07]*(?:\x07|\x1b\\)/g, '');
  let out = '';
  for (let i = 0; i < stripped.length; i++) {
    const code = stripped.charCodeAt(i);
    if (code === 9) {
      out += '  ';
    } else if (code === 10) {
      out += ' ';
    } else if (code === 13 || code === 0x1b) {
      // drop
    } else if (code < 0x20 || code === 0x7f || (code >= 0x80 && code <= 0x9f)) {
      // drop control characters
    } else if (code >= 0xd800 && code <= 0xdbff) {
      const next = stripped.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        out += stripped[i] + stripped[i + 1];
        i++;
      } else {
        out += '\uFFFD';
      }
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      out += '\uFFFD';
    } else {
      out += stripped[i];
    }
  }
  return out;
}

function S(text: string, style: Style = {}): Segment {
  return { text: sanitizeText(text), ...style };
}

function isBinaryLine(line: string): boolean {
  if (!line) return false;
  if (line.includes('\u0000')) return true;
  const cleaned = line
    .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\x1b\][^\x07]*(?:\x07|\x1b\\)/g, '')
    .replace(/\x1b[@-_]/g, '');
  const sample = cleaned.length > 2048 ? cleaned.slice(0, 2048) : cleaned;
  let suspicious = 0;
  for (let i = 0; i < sample.length; i++) {
    const code = sample.charCodeAt(i);
    if (
      (code < 0x20 && code !== 9 && code !== 13) ||
      code === 0x7f ||
      (code >= 0x80 && code <= 0x9f)
    ) {
      suspicious++;
    }
  }
  return suspicious > Math.max(8, sample.length * 0.1);
}

function spaces(n: number): Segment {
  return S(' '.repeat(Math.max(0, n)));
}

function userPrefix(): Segment[] {
  return [S('  '), S('┃', { fg: C.accent }), S('  ')];
}

function shellPrefix(): Segment[] {
  return [S('  '), S('┃', { fg: C.blockBg }), S('  ')];
}

function assistantPrefix(): Segment[] {
  return [spaces(5)];
}

function blockBorder(bar = C.blockBg): Line {
  return {
    segments: [S('  '), S('┃', { fg: bar })],
    bg: C.blockBg,
  };
}

function relativePath(value: string | undefined, baseDir: string | undefined): string {
  if (!value) return '';
  const clean = value.replace(/\/+$/, '') || value;
  if (baseDir) {
    const base = baseDir.replace(/\/+$/, '');
    if (clean === base) return '.';
    if (clean.startsWith(base + '/')) return clean.slice(base.length + 1);
  }
  return clean;
}

function formatDuration(ms: number): string {
  if (ms < 1000) return `${ms}ms`;
  if (ms < 60000) return `${(ms / 1000).toFixed(1)}s`;
  if (ms < 3600000) return `${Math.floor(ms / 60000)}m ${Math.floor((ms % 60000) / 1000)}s`;
  if (ms < 86400000) return `${Math.floor(ms / 3600000)}h ${Math.floor((ms % 3600000) / 60000)}m`;
  return `${Math.floor(ms / 86400000)}d ${Math.floor((ms % 86400000) / 3600000)}h`;
}

function parseInline(text: string, base: Style, codeFg = C.code): Segment[] {
  const out: Segment[] = [];
  let buf = '';
  let i = 0;

  const flush = () => {
    if (buf) {
      out.push(S(buf, base));
      buf = '';
    }
  };

  while (i < text.length) {
    if (text[i] === '`') {
      const end = text.indexOf('`', i + 1);
      if (end !== -1) {
        flush();
        if (end > i + 1) out.push(S(text.slice(i + 1, end), { ...base, fg: codeFg }));
        i = end + 1;
        continue;
      }
    }

    if (text.startsWith('**', i) || text.startsWith('__', i)) {
      const marker = text.slice(i, i + 2);
      const end = text.indexOf(marker, i + 2);
      if (end !== -1 && end > i + 2) {
        flush();
        out.push(...parseInline(text.slice(i + 2, end), { ...base, bold: true }, codeFg));
        i = end + 2;
        continue;
      }
    }

    if (text.startsWith('~~', i)) {
      const end = text.indexOf('~~', i + 2);
      if (end !== -1 && end > i + 2) {
        flush();
        out.push(...parseInline(text.slice(i + 2, end), base, codeFg));
        i = end + 2;
        continue;
      }
    }

    if (text[i] === '[') {
      const close = text.indexOf('](', i + 1);
      if (close !== -1) {
        const end = text.indexOf(')', close + 2);
        if (end !== -1) {
          flush();
          const label = text.slice(i + 1, close);
          out.push(...parseInline(label, { ...base, fg: C.bullet, underline: true }, codeFg));
          i = end + 1;
          continue;
        }
      }
    }

    buf += text[i];
    i++;
  }

  flush();
  return out;
}

function markdownBlock(text: string): Line[] {
  const out: Line[] = [];
  const src = text.replace(/\r\n/g, '\n').trim();
  if (!src) return out;

  const srcLines = src.split('\n');
  let inCode = false;
  let codeLines: string[] = [];

  const flushCode = () => {
    for (const codeLine of codeLines) {
      out.push({
        segments: [...assistantPrefix(), ...(codeLine ? [S(codeLine, { fg: C.text })] : [])],
        cont: assistantPrefix(),
        bg: C.blockBg,
      });
    }
    codeLines = [];
  };

  for (const raw of srcLines) {
    const line = raw.replace(/\s+$/, '');

    if (/^\s*```/.test(line)) {
      if (inCode) {
        inCode = false;
        flushCode();
      } else {
        inCode = true;
        codeLines = [];
      }
      continue;
    }

    if (inCode) {
      codeLines.push(line);
      continue;
    }

    if (line.trim() === '') {
      out.push({ segments: [] });
      continue;
    }

    const heading = line.match(/^\s{0,3}(#{1,6})\s+(.*)$/);
    if (heading) {
      out.push({
        segments: [...assistantPrefix(), ...parseInline(heading[2], { fg: C.accent, bold: true })],
        cont: assistantPrefix(),
      });
      continue;
    }

    if (/^\s{0,3}([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      out.push({ segments: [...assistantPrefix(), S('─'.repeat(40), { fg: C.muted })] });
      continue;
    }

    const quote = line.match(/^\s{0,3}>\s?(.*)$/);
    if (quote) {
      out.push({
        segments: [...assistantPrefix(), S('│ ', { fg: C.muted }), ...parseInline(quote[1], { fg: C.muted })],
        cont: [spaces(7)],
      });
      continue;
    }

    const list = line.match(/^(\s*)([-*+]|\d+\.)\s+(.*)$/);
    if (list) {
      const indent = Math.min(list[1].length, 12);
      const marker = list[2] === '*' || list[2] === '+' ? '- ' : list[2] + ' ';
      out.push({
        segments: [
          spaces(5 + indent),
          S(marker, { fg: C.bullet }),
          ...parseInline(list[3], { fg: C.text }),
        ],
        cont: [spaces(5 + indent + marker.length)],
      });
      continue;
    }

    out.push({
      segments: [...assistantPrefix(), ...parseInline(line, { fg: C.text })],
      cont: assistantPrefix(),
    });
  }

  if (inCode) {
    inCode = false;
    flushCode();
  }

  return out;
}

function userBlock(text: string): Line[] {
  const value = text.replace(/\r\n/g, '\n').trim();
  if (!value) return [];

  const lines: Line[] = [blockBorder(C.accent)];
  for (const raw of value.split('\n')) {
    const prefix = userPrefix();
    lines.push({
      segments: [...prefix, ...(raw ? [S(raw, { fg: C.text })] : [])],
      cont: prefix,
      bg: C.blockBg,
    });
  }
  lines.push(blockBorder(C.accent));
  return lines;
}

function truncateShellOutput(text: string, maxLines = 8): string[] {
  const lines = text.split('\n');
  if (lines.length <= maxLines) return lines;
  if (maxLines <= 1) {
    const n = Math.max(1, lines.length - Math.max(0, maxLines - 1));
    return [`(${n} earlier ${n === 1 ? 'line' : 'lines'})`];
  }
  const earlier = lines.length - (maxLines - 1);
  return [`(${earlier} earlier ${earlier === 1 ? 'line' : 'lines'})`, ...lines.slice(-(maxLines - 1))];
}

function shellBlock(
  command: string,
  output: string,
  opts: { workdir?: string; baseDir?: string; error?: string } = {},
): Line[] {
  const lines: Line[] = [blockBorder()];
  const prefix = shellPrefix();
  const relDir = relativePath(opts.workdir, opts.baseDir);
  const cd = relDir && relDir !== '.' ? `cd ${relDir} && ` : '';
  const commandLines = (cd + command).replace(/\r\n/g, '\n').split('\n');
  commandLines.forEach((cmd, index) => {
    lines.push({
      segments: [
        ...prefix,
        ...(cmd || index === 0 ? [S((index === 0 ? '$ ' : '') + cmd, { fg: C.text })] : []),
      ],
      cont: prefix,
      bg: C.blockBg,
    });
  });

  const outText = (output ?? '').trim();
  const errorText = (opts.error ?? '').trim();
  const body = outText || errorText;
  if (body) {
    lines.push(blockBorder());
    const displayLines: string[] = [];
    for (const rawLine of truncateShellOutput(body)) {
      if (isBinaryLine(rawLine)) {
        if (displayLines[displayLines.length - 1] !== '[binary output]') {
          displayLines.push('[binary output]');
        }
      } else {
        displayLines.push(rawLine);
      }
    }
    for (const outLine of displayLines) {
      const style = outText ? C.muted : C.error;
      lines.push({
        segments: [...prefix, ...(outLine ? [S(outLine, { fg: style })] : [])],
        cont: prefix,
        bg: C.blockBg,
      });
    }
  }

  lines.push(blockBorder());
  return lines;
}

function editBlock(path: string, patch: string): Line[] {
  const lines: Line[] = [blockBorder()];
  const prefix = shellPrefix();
  lines.push({
    segments: [...prefix, S('← Edit ', { fg: C.muted }), S(path, { fg: C.muted })],
    cont: prefix,
    bg: C.blockBg,
  });

  const patchLines = (patch ?? '').replace(/\r\n/g, '\n').split('\n');
  const body = patchLines.filter(
    (line) => !/^(Index: |={3,}|--- |\+\+\+ )/.test(line) && line !== '',
  );
  if (body.length > 0) {
    lines.push(blockBorder());
    for (const line of body) {
      let fg = C.muted;
      if (line.startsWith('@@')) fg = C.bullet;
      else if (line.startsWith('+')) fg = C.code;
      else if (line.startsWith('-')) fg = C.removed;
      lines.push({
        segments: [...prefix, S(line, { fg })],
        cont: prefix,
        bg: C.blockBg,
      });
    }
  }

  lines.push(blockBorder());
  return lines;
}

function writeBlock(path: string, content: string): Line[] {
  const lines: Line[] = [blockBorder()];
  const prefix = shellPrefix();
  lines.push({
    segments: [...prefix, S('# Wrote ', { fg: C.muted }), S(path, { fg: C.muted })],
    cont: prefix,
    bg: C.blockBg,
  });
  const body = (content ?? '').replace(/\r\n/g, '\n').replace(/\s+$/, '');
  if (body) {
    lines.push(blockBorder());
    for (const raw of body.split('\n')) {
      lines.push({
        segments: [...prefix, ...(raw ? [S(raw, { fg: C.text })] : [])],
        cont: prefix,
        bg: C.blockBg,
      });
    }
  }
  lines.push(blockBorder());
  return lines;
}

function toolOutput(state: any): string {
  if (!state) return '';
  if (state.status === 'error') return state.error?.message ?? '';
  if (state.status === 'streaming') return '';
  const content = state.content;
  if (!Array.isArray(content)) return '';
  return content
    .map((item: any) => {
      if (item?.type === 'text') return item.text ?? '';
      return item?.name ?? item?.uri ?? '';
    })
    .join('\n');
}

function toolInput(part: any): Record<string, any> {
  const input = part?.state?.input;
  if (input && typeof input === 'object' && !Array.isArray(input)) return input;
  return {};
}

function toolError(part: any): string {
  const state = part?.state;
  if (state?.status !== 'error') return '';
  return state.error?.message ?? '';
}

function isExplorationTool(name: string): boolean {
  return ['read', 'grep', 'glob', 'list', 'webfetch', 'websearch'].includes(name);
}

function toolDetail(part: any, baseDir: string | undefined): { icon: string; segments: Segment[] } {
  const name = String(part?.name ?? 'tool');
  const input = toolInput(part);
  const metadata = part?.state?.metadata ?? {};
  const failed = part?.state?.status === 'error';
  const icon = failed ? '✗' : '→';
  const muted = failed ? C.error : C.muted;

  if (name === 'read') {
    let path = relativePath(input.path, baseDir) || 'file';
    if (input.offset !== undefined || input.limit !== undefined) {
      const start = input.offset ?? 1;
      const end = input.limit ? start + input.limit - 1 : '';
      path += `:${start}-${end}`;
    }
    return { icon, segments: [S(`Read ${path}`, { fg: muted })] };
  }

  if (name === 'grep') {
    const segs: Segment[] = [S(`Grep "${input.pattern ?? ''}"`, { fg: muted })];
    if (input.path) segs.push(S(` in ${relativePath(input.path, baseDir)}`, { fg: muted }));
    if (metadata.matches !== undefined) {
      segs.push(
        S(` (${metadata.matches} ${metadata.matches === 1 ? 'match' : 'matches'})`, { fg: muted }),
      );
    }
    return { icon: failed ? icon : '✱', segments: segs };
  }

  if (name === 'glob') {
    const segs: Segment[] = [S(`Glob "${input.pattern ?? ''}"`, { fg: muted })];
    if (input.path) segs.push(S(` in ${relativePath(input.path, baseDir)} `, { fg: muted }));
    if (metadata.count !== undefined) {
      segs.push(S(`(${metadata.count} ${metadata.count === 1 ? 'match' : 'matches'})`, { fg: muted }));
    }
    return { icon: failed ? icon : '✱', segments: segs };
  }

  if (name === 'list') {
    return {
      icon,
      segments: [S(`List ${relativePath(input.path, baseDir) || '.'}`, { fg: muted })],
    };
  }

  if (name === 'webfetch') {
    return { icon: failed ? icon : '%', segments: [S(`WebFetch ${input.url ?? ''}`, { fg: muted })] };
  }

  if (name === 'websearch') {
    const via = metadata.provider ? ` via ${metadata.provider}` : '';
    return {
      icon: failed ? icon : '◈',
      segments: [S(`Web Search${via} "${input.query ?? ''}"`, { fg: muted })],
    };
  }

  return { icon: failed ? icon : '✓', segments: [S(formatGenericTool(name, input, baseDir), { fg: muted })] };
}

function formatGenericTool(name: string, input: Record<string, any>, baseDir: string | undefined): string {
  const value =
    input.description ??
    input.path ??
    input.command ??
    input.pattern ??
    input.query ??
    input.url ??
    Object.values(input).find((item) => typeof item === 'string');
  if (typeof value === 'string' && value.trim()) {
    const text = input.path === value ? relativePath(value, baseDir) : value;
    return `${name} ${text.replace(/\s+/g, ' ').trim()}`;
  }
  return name;
}

function explorationSummary(tools: any[]): string {
  const counts = new Map<string, number>();
  for (const part of tools) {
    const name = String(part?.name ?? '');
    let kind = name;
    if (name === 'grep' || name === 'glob' || name === 'websearch') kind = 'search';
    else if (name === 'webfetch') kind = 'fetch';
    counts.set(kind, (counts.get(kind) ?? 0) + 1);
  }
  const pieces = [...counts.entries()].map(([kind, count]) => {
    if (count === 1) return `1 ${kind}`;
    if (kind === 'search' || kind === 'fetch') return `${count} ${kind}es`;
    return `${count} ${kind}s`;
  });
  return `Explored: ${pieces.join(', ')}`;
}

function thoughtBlock(part: any): Line[] {
  const text = String(part?.text ?? '').trim();
  if (!text) return [];

  const created = part?.time?.created;
  const completed = part?.time?.completed;
  const duration =
    typeof created === 'number' && typeof completed === 'number' && completed >= created
      ? `: ${formatDuration(completed - created)}`
      : '';

  const bar = () => [S('     '), S('┃', { fg: C.thoughtBorder })];
  const prefix = () => [...bar(), S(' ')];
  const lines: Line[] = [
    {
      segments: [...prefix(), S(`Thought${duration}`, { fg: C.warning })],
      cont: prefix(),
    },
  ];

  lines.push({ segments: [] });
  const bodyLines = text.replace(/\r\n/g, '\n').split('\n');
  for (const raw of bodyLines) {
    if (raw.trim() === '') {
      lines.push({ segments: bar() });
    } else {
      lines.push({
        segments: [...prefix(), ...parseInline(raw, { fg: C.muted }, C.muted)],
        cont: prefix(),
      });
    }
  }
  return lines;
}

function explorationBlock(tools: any[], baseDir: string | undefined): Line[] {
  const lines: Line[] = [
    {
      segments: [...assistantPrefix(), S('→ ', { fg: C.muted }), S(explorationSummary(tools), { fg: C.muted })],
      cont: [spaces(7)],
    },
  ];
  for (const part of tools) {
    const detail = toolDetail(part, baseDir);
    lines.push({
      segments: [...assistantPrefix(), S(detail.icon + ' ', { fg: C.muted }), ...detail.segments],
      cont: [spaces(7)],
    });
    const error = toolError(part);
    if (error) {
      lines.push({
        segments: [...assistantPrefix(), S('  ↳ ', { fg: C.error }), S(error, { fg: C.error })],
        cont: [spaces(7)],
      });
    }
  }
  return lines;
}

function activityToolBlock(part: any, baseDir: string | undefined): Line[][] {
  const name = String(part?.name ?? 'tool');
  const input = toolInput(part);
  const state = part?.state ?? {};
  const error = toolError(part);

  if (name === 'shell') {
    const output = toolOutput(state);
    return [
      shellBlock(String(input.command ?? ''), output, {
        workdir: typeof input.workdir === 'string' ? input.workdir : undefined,
        baseDir,
        error,
      }),
    ];
  }

  if (name === 'edit') {
    const files = Array.isArray(state.metadata?.files) ? state.metadata.files : [];
    if (files.length > 0) {
      return files.map((file: any) =>
        editBlock(
          relativePath(file?.file ?? file?.relativePath ?? input.path, baseDir) || String(input.path ?? ''),
          String(file?.patch ?? ''),
        ),
      );
    }
    return [
      [
        {
          segments: [
            ...assistantPrefix(),
            S('← ', { fg: C.muted }),
            S(`Edit ${relativePath(input.path, baseDir) || 'file'}`, { fg: C.muted }),
          ],
          cont: [spaces(7)],
        },
      ],
    ];
  }

  if (name === 'write') {
    return [
      writeBlock(
        relativePath(input.path, baseDir) || 'file',
        typeof input.content === 'string' ? input.content : '',
      ),
    ];
  }

  if (name === 'patch') {
    const files = Array.isArray(state.metadata?.files) ? state.metadata.files : [];
    if (files.length > 0) {
      return files.map((file: any) =>
        editBlock(
          relativePath(file?.file ?? file?.relativePath ?? input.path, baseDir) || String(input.path ?? 'file'),
          String(file?.patch ?? ''),
        ),
      );
    }
  }

  const detail = toolDetail(part, baseDir);
  const lines: Line[] = [
    {
      segments: [...assistantPrefix(), S(detail.icon + ' ', { fg: C.muted }), ...detail.segments],
      cont: [spaces(7)],
    },
  ];
  if (error) {
    lines.push({
      segments: [...assistantPrefix(), S('  ↳ ', { fg: C.error }), S(error, { fg: C.error })],
      cont: [spaces(7)],
    });
  }
  return [lines];
}

function assistantBlocks(message: any, baseDir: string | undefined): Line[][] {
  const blocks: Line[][] = [];
  let exploration: any[] = [];

  const flushExploration = () => {
    if (exploration.length === 0) return;
    blocks.push(explorationBlock(exploration, baseDir));
    exploration = [];
  };

  for (const part of message?.content ?? []) {
    if (part?.type === 'tool' && isExplorationTool(String(part?.name ?? ''))) {
      exploration.push(part);
      continue;
    }

    flushExploration();

    if (part?.type === 'reasoning') {
      const block = thoughtBlock(part);
      if (block.length) blocks.push(block);
    } else if (part?.type === 'text') {
      const block = markdownBlock(String(part?.text ?? ''));
      if (block.length) blocks.push(block);
    } else if (part?.type === 'tool') {
      blocks.push(...activityToolBlock(part, baseDir));
    }
  }

  flushExploration();
  return blocks;
}

export function formatTranscript(info: any, messages: any[]): Transcript {
  const baseDir =
    info?.location?.directory ?? (typeof info?.directory === 'string' ? info.directory : undefined);
  const blocks: Line[][] = [];

  for (const message of messages ?? []) {
    if (!message) continue;

    if (message.type === 'user') {
      const block = userBlock(String(message.text ?? ''));
      if (block.length) blocks.push(block);
      continue;
    }

    if (message.type === 'shell') {
      blocks.push(
        shellBlock(String(message.command ?? ''), String(message.output?.output ?? ''), {
          baseDir,
        }),
      );
      continue;
    }

    if (message.type === 'compaction' && message.status === 'completed' && message.summary) {
      blocks.push(markdownBlock(String(message.summary)));
      continue;
    }

    if (message.type === 'assistant') {
      blocks.push(...assistantBlocks(message, baseDir));
    }
  }

  const lines: Line[] = [];
  for (const block of blocks) {
    if (block.length === 0) continue;
    if (lines.length > 0) lines.push({ segments: [] });
    lines.push(...block);
  }

  while (lines.length > 0 && lines[lines.length - 1].segments.length === 0) {
    lines.pop();
  }

  return { lines };
}
