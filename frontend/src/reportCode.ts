/* Code somebody fenced in a report, taken apart into coloured pieces.
 *
 * A body is still never markup -- see `@/components/ReportText.vue`. Nothing
 * here produces HTML: a block of code comes back as a list of `{ kind, value }`
 * tokens, and the page draws each one as text inside a span. A word the
 * tokenizer does not understand is a token too, so every character of what
 * somebody typed is accounted for and the only thing a grammar can get wrong is
 * a colour.
 *
 * The grammars are small on purpose. Highlighting here is for reading a snippet
 * in a bug report, not for an editor: a comment, a string, a number, a keyword
 * and a capitalised name cover almost all of what a reader needs, and a
 * language nobody wrote a grammar for still gets the block, the monospace and
 * the scrollbar -- just in one colour.
 */

export type TokenKind =
  | 'plain'
  | 'comment'
  | 'string'
  | 'number'
  | 'keyword'
  | 'type'
  | 'label'
  | 'operator'

export type Token = { kind: TokenKind; value: string }

/* What opened a code block: which character fenced it and how many of them,
 * since the closing fence has to match and may be longer. */
export type Fence = { marker: string; length: number; language: string | null }

export type Segment =
  | { kind: 'text'; text: string }
  | { kind: 'code'; language: string | null; tokens: Token[] }

type Rule = { kind: TokenKind; pattern: RegExp }

/* Every rule is anchored with `y` and tried at the cursor, so a grammar is read
 * in order: whichever rule matches first at that position wins. */
const rule = (kind: TokenKind, source: string, flags = ''): Rule => ({
  kind,
  pattern: new RegExp(source, `${flags}y`),
})

/* A keyword only ends a word -- it does not have to start one, because the
 * identifier rule below has already eaten anything that does. `data` in
 * `database` therefore never matches: the `\b` fails and the alternation falls
 * through to the identifier. */
const keywords = (list: string[], flags = ''): Rule =>
  rule('keyword', `(?:${list.join('|')})\\b`, flags)

const NUMBER =
  '(?:0[xX][0-9a-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d+)?)'

/* Haskell. The one grammar worth real care, since it is what gets pasted into
 * this tracker.
 *
 * Identifiers come before the character literal on purpose: a prime is part of
 * a name here, so `xs'` has to be read as a name before a lone `'` can be read
 * as the start of `'a'`. */
const HASKELL: Rule[] = [
  rule('comment', '\\{-#[\\s\\S]*?(?:#-\\}|$)'),
  rule('comment', '\\{-[\\s\\S]*?(?:-\\}|$)'),
  /* `--` opens a comment only when what follows is not more operator: `-->` is
     an operator somebody defined, `-- a note` is a note. */
  rule('comment', '--+(?![!#$%&*+./<=>?@\\\\^|~:])[^\\n]*'),
  rule('string', '"(?:\\\\[\\s\\S]|[^"\\\\\\n])*"?'),
  keywords([
    'case', 'class', 'data', 'default', 'deriving', 'do', 'else', 'family',
    'forall', 'foreign', 'hiding', 'if', 'import', 'infixl', 'infixr', 'infix',
    'instance', 'in', 'let', 'mdo', 'module', 'newtype', 'of', 'pattern',
    'proc', 'qualified', 'rec', 'then', 'type', 'where', 'anyclass', 'stock',
    'via',
  ]),
  /* A qualified name reads as one word: `Arkham.Matcher.EnemyAt` is a name, not
     three names and two dots. */
  rule('type', "[A-Z][\\w']*(?:\\.[A-Z][\\w']*)*"),
  rule('plain', "[a-z_][\\w']*"),
  /* An overloaded label -- `#horror`, `#willpower` -- is a value in this
     codebase and reads better as one than as a `#` beside a word. */
  rule('label', "#[a-zA-Z][\\w']*"),
  rule('string', "'(?:\\\\[\\s\\S]{1,8}|[^'\\\\\\n])'"),
  rule('number', NUMBER),
  rule('operator', '[-!#$%&*+./<=>?@\\\\^|~:=]+'),
]

const TYPESCRIPT: Rule[] = [
  rule('comment', '//[^\\n]*'),
  rule('comment', '/\\*[\\s\\S]*?(?:\\*/|$)'),
  rule('string', '"(?:\\\\[\\s\\S]|[^"\\\\\\n])*"?'),
  rule('string', "'(?:\\\\[\\s\\S]|[^'\\\\\\n])*'?"),
  rule('string', '`(?:\\\\[\\s\\S]|[^`\\\\])*`?'),
  keywords([
    'abstract', 'any', 'as', 'async', 'await', 'boolean', 'break', 'case',
    'catch', 'class', 'const', 'constructor', 'continue', 'declare', 'default',
    'delete', 'do', 'else', 'enum', 'export', 'extends', 'false', 'finally',
    'for', 'from', 'function', 'if', 'implements', 'import', 'infer',
    'instanceof', 'interface', 'in', 'is', 'keyof', 'let', 'new', 'null',
    'number', 'of', 'private', 'protected', 'public', 'readonly', 'return',
    'satisfies', 'static', 'string', 'super', 'switch', 'this', 'throw',
    'true', 'try', 'typeof', 'type', 'undefined', 'unknown', 'var', 'void',
    'while', 'yield', 'never',
  ]),
  rule('type', '[A-Z][\\w$]*'),
  rule('plain', '[a-zA-Z_$][\\w$]*'),
  rule('number', NUMBER),
  rule('operator', '[-+*/%=<>!&|^~?:]+'),
]

const JSON_RULES: Rule[] = [
  /* A key is a string the colon gives a different job to, and colouring it
     apart is most of what makes a pasted blob readable. */
  rule('label', '"(?:\\\\[\\s\\S]|[^"\\\\])*"(?=\\s*:)'),
  rule('string', '"(?:\\\\[\\s\\S]|[^"\\\\])*"?'),
  keywords(['true', 'false', 'null']),
  rule('number', `-?${NUMBER}`),
]

const SHELL: Rule[] = [
  rule('comment', '(?<![\\w$])#[^\\n]*'),
  rule('string', '"(?:\\\\[\\s\\S]|[^"\\\\])*"?'),
  rule('string', "'[^']*'?"),
  rule('label', '\\$(?:\\{[^}\\n]*\\}?|[\\w@*#?!-]+)'),
  keywords([
    'case', 'declare', 'done', 'do', 'elif', 'else', 'esac', 'export', 'fi',
    'for', 'function', 'if', 'in', 'local', 'readonly', 'return', 'select',
    'set', 'shift', 'source', 'then', 'time', 'trap', 'unset', 'until',
    'while',
  ]),
  rule('plain', '[a-zA-Z_][\\w-]*'),
  rule('number', NUMBER),
  rule('operator', '[|&;<>=]+'),
]

const SQL: Rule[] = [
  rule('comment', '--[^\\n]*'),
  rule('comment', '/\\*[\\s\\S]*?(?:\\*/|$)'),
  rule('string', "'(?:''|[^'])*'?"),
  rule('label', '"(?:""|[^"])*"?'),
  keywords(
    [
      'add', 'alter', 'all', 'and', 'as', 'asc', 'begin', 'between', 'by',
      'cascade', 'case', 'column', 'commit', 'conflict', 'constraint',
      'count', 'create', 'default', 'delete', 'desc', 'distinct', 'drop',
      'else', 'end', 'exists', 'foreign', 'from', 'group', 'having', 'index',
      'inner', 'insert', 'into', 'in', 'join', 'key', 'left', 'limit', 'not',
      'nothing', 'null', 'offset', 'on', 'or', 'order', 'outer', 'primary',
      'references', 'returning', 'right', 'rollback', 'select', 'set',
      'table', 'then', 'true', 'false', 'union', 'unique', 'update', 'values',
      'view', 'when', 'where', 'with',
    ],
    'i',
  ),
  rule('plain', '[a-zA-Z_][\\w$]*'),
  rule('number', NUMBER),
  rule('operator', '[-+*/%=<>!|]+'),
]

/* What a reader may write in the fence, and the grammar it means. A name that
 * is not here is still a code block; it just comes back in one colour. */
const GRAMMARS: Record<string, Rule[]> = {
  haskell: HASKELL,
  hs: HASKELL,
  lhs: HASKELL,
  cabal: HASKELL,
  typescript: TYPESCRIPT,
  ts: TYPESCRIPT,
  tsx: TYPESCRIPT,
  javascript: TYPESCRIPT,
  js: TYPESCRIPT,
  jsx: TYPESCRIPT,
  mjs: TYPESCRIPT,
  cjs: TYPESCRIPT,
  vue: TYPESCRIPT,
  json: JSON_RULES,
  jsonc: JSON_RULES,
  json5: JSON_RULES,
  bash: SHELL,
  sh: SHELL,
  shell: SHELL,
  zsh: SHELL,
  console: SHELL,
  makefile: SHELL,
  make: SHELL,
  sql: SQL,
  psql: SQL,
  postgres: SQL,
  postgresql: SQL,
}

export const grammarFor = (language: string | null): Rule[] | null =>
  language ? (GRAMMARS[language.toLowerCase()] ?? null) : null

/* Every character ends up in exactly one token: whatever no rule claims is
 * gathered into the plain token beside it. */
export const highlight = (code: string, language: string | null): Token[] => {
  const rules = grammarFor(language)
  if (!rules) return code === '' ? [] : [{ kind: 'plain', value: code }]

  const tokens: Token[] = []
  let plain = ''
  let at = 0

  const keepPlain = () => {
    if (plain !== '') tokens.push({ kind: 'plain', value: plain })
    plain = ''
  }

  while (at < code.length) {
    let found: Token | null = null
    for (const { kind, pattern } of rules) {
      pattern.lastIndex = at
      const match = pattern.exec(code)
      if (match && match[0] !== '') {
        found = { kind, value: match[0] }
        break
      }
    }

    if (found) {
      keepPlain()
      /* A rule that only decides a name is a name adds nothing a colour can
         show, so it joins the plain run rather than opening a span. */
      if (found.kind === 'plain') plain += found.value
      else tokens.push(found)
      at += found.value.length
    } else {
      plain += code[at]
      at += 1
    }
  }

  keepPlain()
  return tokens
}

const FENCE_OPEN = /^ {0,3}(`{3,}|~{3,})[ \t]*([^\n]*)$/
const FENCE_CLOSE = /^ {0,3}(`{3,}|~{3,})[ \t]*$/

/* The line that opens a block, or nothing. The language is the first word of
 * the info string -- ```haskell, and also the ```haskell title=x that other
 * trackers accept. A backtick inside the info string means the line was never
 * a fence, which is what keeps a sentence about ``code`` out of this. */
export const openingFence = (line: string): Fence | null => {
  const match = FENCE_OPEN.exec(line)
  if (!match) return null
  const marker = match[1][0]
  if (marker === '`' && match[2].includes('`')) return null
  const word = match[2].trim().split(/[\s,]+/)[0] ?? ''
  return { marker, length: match[1].length, language: word === '' ? null : word }
}

export const closesFence = (line: string, fence: Fence): boolean => {
  const match = FENCE_CLOSE.exec(line)
  return match !== null && match[1][0] === fence.marker && match[1].length >= fence.length
}

const blank = (line: string) => line.trim() === ''

/* One run of text, split into the prose and the code blocks in it.
 *
 * A block nobody closed runs to the end of the text rather than reverting to
 * prose: somebody who opened a fence meant the rest to be code, and a reader
 * who sees it as code can see the missing fence. */
export const segmentsOf = (text: string): Segment[] => {
  const lines = text.split('\n')
  const segments: Segment[] = []
  let prose: string[] = []
  let at = 0

  const keepProse = () => {
    /* The blank line somebody left around a fence was the separation; the
       blocks carry that now, so keeping it would read as a hole. */
    while (prose.length > 0 && blank(prose[prose.length - 1])) prose.pop()
    if (prose.some((line) => !blank(line))) segments.push({ kind: 'text', text: prose.join('\n') })
    prose = []
  }

  while (at < lines.length) {
    const fence = openingFence(lines[at])
    if (!fence) {
      if (!(prose.length === 0 && segments.length > 0 && blank(lines[at]))) prose.push(lines[at])
      at += 1
      continue
    }

    keepProse()
    at += 1
    const body: string[] = []
    while (at < lines.length && !closesFence(lines[at], fence)) {
      body.push(lines[at])
      at += 1
    }
    at += 1

    while (body.length > 0 && blank(body[body.length - 1])) body.pop()
    segments.push({
      kind: 'code',
      language: fence.language,
      tokens: highlight(body.join('\n'), fence.language),
    })
  }

  keepProse()
  return segments
}
