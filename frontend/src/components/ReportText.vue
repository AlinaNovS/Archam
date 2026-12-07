<script setup lang="ts">
/* A report body or reply, as written.
 *
 * Rendered as text, never as markup: every word of it was typed by a player.
 * Links are picked out and emitted as real elements rather than by building a
 * string of HTML, so there is no path from what someone writes to something the
 * browser will run.
 *
 * No markdown, with one exception: a line opened with `>` reads as a quotation
 * everywhere people write, and replies here are already written that way, so
 * such a run of lines is set off as a quote. Only the marker is consumed; the
 * words inside it are still drawn as text, link by link, like any other line.
 * Nothing else in a body is interpreted, and the imported GitHub bodies carry
 * some markdown that shows through as the characters it is, which is the honest
 * reading of a plain-text field.
 *
 * A fenced block -- ```haskell and the lines under it -- is the second, for the
 * same reason: a snippet of the engine is most of what a report about the engine
 * is made of, and three backticks is how everyone types one. It is still not
 * markup. The block is set in monospace and coloured by `@/reportCode`, which
 * hands back tokens, not HTML, and the page draws each token as text; inside a
 * block nothing else is read at all, so a URL or a `#6136` in code stays the
 * characters somebody wrote. The quote markers are the one thing still stripped
 * there, and only as deep as the fence was quoted, so a reply quoting a block
 * keeps it while a line of code that begins with `>` stays code.
 *
 * An image this site stored is the next exception, and it is still not markup:
 * the address is matched against where uploads go, and nothing else is ever
 * drawn in place -- see `@/reportImages`.
 *
 * `#6136` is the last: a reference to another report, which is what it meant
 * on the issues this tracker replaced. Which numbers are reports this reader
 * can open is the server's answer, in `references` -- a number nobody filed, or
 * one only its author and an admin may read, stays the text somebody typed
 * rather than becoming a link to a 404.
 */
import { computed } from 'vue'
import type { ReportRef } from '@/arkham/api'
import { isLink, isReportImage, REPORT_URL_PATTERN } from '@/reportImages'
import { closesFence, grammarFor, openingFence, segmentsOf } from '@/reportCode'
import type { Fence, Token } from '@/reportCode'

const props = defineProps<{ text: string; references?: ReportRef[] }>()

type Piece = { kind: 'text' | 'link' | 'image'; value: string } | { kind: 'ref'; ref: ReportRef }

/* The prose of a block, or one fenced snippet in it. */
type Part =
  | { kind: 'prose'; pieces: Piece[] }
  | { kind: 'code'; language: string | null; known: boolean; tokens: Token[] }

/* A run of lines quoted to the same depth, or a run of unquoted ones. Depth is
 * flattened to a number rather than nested blocks: the indent is drawn from it,
 * which is all the nesting a reader needs, and the template stays a flat list
 * instead of a component that renders itself. */
type Block = { depth: number; parts: Part[] }

/* `> ` as people type it, including the `>>` of a quote inside a quote and the
 * few spaces an editor may have left in front. */
const QUOTE_MARKER = /^ {0,3}>[ \t]?/

/* `#6136`, and nothing that only looks like it: digits straight after a hash
 * that opens the word. `in #6136` is a reference; the `#2` of `sha#2` or of
 * `##2` is part of something else somebody wrote. URLs are taken out of the
 * text before this ever sees it, so a fragment is never matched. */
const REFERENCE_PATTERN = /(?<![\w#])#(\d{1,9})\b/g

const MAX_QUOTE_DEPTH = 4

const strip = (line: string, limit = MAX_QUOTE_DEPTH): { depth: number; rest: string } => {
  let depth = 0
  let rest = line
  while (depth < limit && QUOTE_MARKER.test(rest)) {
    rest = rest.replace(QUOTE_MARKER, '')
    depth += 1
  }
  return { depth, rest }
}

const referenced = computed(
  () => new Map((props.references ?? []).map((ref) => [ref.number, ref])),
)

/* The references in one run of plain text, as pieces. Everything between them
 * is still text, including a `#12` that is not a report: `referenced` decides,
 * and what it does not know is left alone. */
const withReferences = (text: string): Piece[] => {
  const pieces: Piece[] = []
  let at = 0

  for (const match of text.matchAll(REFERENCE_PATTERN)) {
    const ref = referenced.value.get(Number(match[1]))
    if (!ref) continue
    const start = match.index ?? 0
    if (start > at) pieces.push({ kind: 'text', value: text.slice(at, start) })
    pieces.push({ kind: 'ref', ref })
    at = start + match[0].length
  }

  if (at < text.length) pieces.push({ kind: 'text', value: text.slice(at) })
  return pieces
}

const piecesOf = (text: string): Piece[] =>
  text
    .split(REPORT_URL_PATTERN)
    .filter((part) => part !== '')
    .flatMap((part): Piece[] =>
      isReportImage(part)
        ? [{ kind: 'image', value: part }]
        : isLink(part)
          ? [{ kind: 'link', value: part }]
          : withReferences(part),
    )

const partsOf = (text: string): Part[] =>
  segmentsOf(text).map((segment): Part =>
    segment.kind === 'code'
      ? {
          kind: 'code',
          language: segment.language,
          known: grammarFor(segment.language) !== null,
          tokens: segment.tokens,
        }
      : { kind: 'prose', pieces: piecesOf(segment.text) },
  )

const blocks = computed<Block[]>(() => {
  const runs: { depth: number; lines: string[] }[] = []
  let fence: Fence | null = null
  let fenceDepth = 0

  const linesAt = (depth: number): string[] => {
    const open = runs[runs.length - 1]
    if (open && open.depth === depth) return open.lines
    const lines: string[] = []
    runs.push({ depth, lines })
    return lines
  }

  for (const line of props.text.split('\n')) {
    /* Inside a block the depth is the fence's, whatever the line looks like:
       a blank line and a line of code opening with `>` both belong to the
       snippet, not to a quotation around it. */
    if (fence) {
      const { rest } = strip(line, fenceDepth)
      linesAt(fenceDepth).push(rest)
      if (closesFence(rest, fence)) fence = null
      continue
    }

    const { depth, rest } = strip(line)
    linesAt(depth).push(rest)
    const opened = openingFence(rest)
    if (opened) {
      fence = opened
      fenceDepth = depth
    }
  }

  /* The blank line somebody left before or after a quotation separated it from
     the text around it; the blocks do that now, so it would read as a hole. One
     that is interior to a run is theirs and is kept. */
  const trimmed = runs.map(({ depth, lines }, index) => {
    const body = [...lines]
    if (index > 0) while (body.length > 0 && body[0].trim() === '') body.shift()
    if (index < runs.length - 1) while (body.length > 0 && body[body.length - 1].trim() === '') body.pop()
    return { depth, text: body.join('\n') }
  })

  return trimmed
    .filter(({ text }) => text !== '')
    .map(({ depth, text }) => ({ depth, parts: partsOf(text) }))
    .filter(({ parts }) => parts.length > 0)
})
</script>

<template>
  <div class="report-text">
    <component
      :is="block.depth > 0 ? 'blockquote' : 'div'"
      v-for="(block, blockIndex) in blocks"
      :key="blockIndex"
      class="block"
      :class="{ quote: block.depth > 0 }"
      :style="block.depth > 1 ? { marginInlineStart: `${(block.depth - 1) * 12}px` } : undefined"
    >
      <template v-for="(part, partIndex) in block.parts" :key="partIndex">
        <div v-if="part.kind === 'code'" class="code">
          <span v-if="part.language" class="language">{{ part.language.toLowerCase() }}</span>
          <pre :class="{ unlit: !part.known }"><code><span v-for="(token, tokenIndex) in part.tokens" :key="tokenIndex" :class="`t-${token.kind}`">{{ token.value }}</span></code></pre>
        </div>
        <template v-else-if="part.kind === 'prose'">
          <template v-for="(piece, index) in part.pieces" :key="index">
            <!-- Full size in a new tab, since a screenshot is shown here at
                 whatever width the column has and the detail is usually the
                 point. -->
            <a
              v-if="piece.kind === 'image'"
              class="shot"
              :href="piece.value"
              rel="noreferrer noopener"
              target="_blank"
            ><img :src="piece.value" :alt="$t('reports.image.attached')" loading="lazy" /></a>
            <a
              v-else-if="piece.kind === 'link'"
              :href="piece.value"
              rel="noreferrer noopener"
              target="_blank"
            >{{ piece.value }}</a>
            <RouterLink
              v-else-if="piece.kind === 'ref'"
              class="ref"
              :to="{ name: 'Report', params: { number: piece.ref.number } }"
              :title="$t('reports.reference', {
                title: piece.ref.title,
                status: $t(`reports.status.${piece.ref.status}`, piece.ref.status),
              })"
            >#{{ piece.ref.number }}</RouterLink>
            <template v-else>{{ piece.value }}</template>
          </template>
        </template>
      </template>
    </component>
  </div>
</template>

<style scoped>
.report-text {
  line-height: 1.55;
  overflow-wrap: anywhere;
  white-space: pre-wrap;
}

/* The blocks carry the spacing between them, so the text itself keeps every
   newline it was written with. */
.block + .block {
  margin-top: 8px;
}

/* A quotation reads as somebody else's words: stepped back in color, with the
   rule down its side doing the work the `>` did in the source. */
.quote {
  border-inline-start: 3px solid color-mix(in srgb, var(--guardian) 55%, var(--box-border));
  color: color-mix(in srgb, var(--text) 68%, var(--background));
  margin: 0;
  padding: 2px 0 2px 10px;
}

a {
  color: var(--guardian);
  text-decoration: underline;
  text-underline-offset: 2px;
}

/* A reference is a word in a sentence, so it keeps the text's weight and only
   the link color -- a number set apart from the words around it reads as a
   button. */
.ref {
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

/* A block, not a word in the sentence: an image on the text's own baseline
   drags the line it sits on to its full height. */
.shot {
  display: block;
  margin: 8px 0;
  max-width: 100%;
  width: fit-content;
}

.shot img {
  border: 1px solid var(--box-border);
  border-radius: 5px;
  display: block;
  max-height: 420px;
  max-width: 100%;
  object-fit: contain;
}

/* A snippet is a surface of its own, darker than the panel it sits in, so the
   eye can tell at a glance which words were typed as code. It scrolls rather
   than wraps: a line of code broken somewhere the reader cannot see is worse
   than a scrollbar. */
.code {
  background: var(--background-dark);
  border: 1px solid var(--box-border);
  border-radius: 6px;
  margin: 8px 0;
  max-width: 100%;
  overflow: hidden;
  white-space: normal;
}

.code pre {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 13px;
  line-height: 1.5;
  margin: 0;
  overflow-x: auto;
  padding: 10px 12px;
  tab-size: 2;
  white-space: pre;
}

/* The fence's word, where a reader looks to see which language was claimed --
   and, when nothing is coloured, why. */
.language {
  border-bottom: 1px solid var(--box-border);
  color: color-mix(in srgb, var(--text) 45%, var(--background));
  display: block;
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 11px;
  letter-spacing: 0.04em;
  padding: 3px 12px;
}

/* A language nobody wrote a grammar for: one colour, and a hair softer than
   the prose so the box still reads as code. */
.unlit {
  color: color-mix(in srgb, var(--text) 85%, var(--background));
}

/* Nord, because the panels around it are: #2e3440 is where this palette
   starts. */
.t-comment {
  color: #8795ad;
  font-style: italic;
}

.t-string {
  color: #a3be8c;
}

.t-number {
  color: #b48ead;
}

.t-keyword {
  color: #81a1c1;
}

.t-type {
  color: #8fbcbb;
}

.t-label {
  color: #ebcb8b;
}

.t-operator {
  color: #a9b8d0;
}
</style>
