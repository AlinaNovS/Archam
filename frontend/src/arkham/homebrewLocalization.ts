// Per-homebrew-box translation coverage, discovered the same way
// `homebrewData.ts` discovers campaign/scenario JSON: count the locale files
// present under `frontend/homebrew/<slug>/locales/<locale>/` and compare EN
// (the box's full content) against any other UI locale to classify it as
// fully, partially, or not translated for that locale. Purely a count of
// *files present*, not a per-key diff — a box whose `ru/` folder has the same
// file names as `en/` but with some untranslated strings inside would still
// read as "full" here; good enough for a picker-level status note.
const enModules = import.meta.glob('@homebrew/*/locales/en/*.json', { eager: true }) as Record<
  string,
  unknown
>

const otherLocaleModules = import.meta.glob('@homebrew/*/locales/*/*.json', {
  eager: true,
}) as Record<string, unknown>

function slugOf(path: string): string | null {
  const m = path.match(/\/([^/]+)\/locales\/([^/]+)\/[^/]+\.json$/)
  return m ? m[1] : null
}

function localeOf(path: string): string | null {
  const m = path.match(/\/locales\/([^/]+)\//)
  return m ? m[1] : null
}

export type HomebrewLocalizationStatus = 'full' | 'partial' | 'none'

function countsFor(modules: Record<string, unknown>, locale?: string): Record<string, number> {
  const counts: Record<string, number> = {}
  for (const path of Object.keys(modules)) {
    if (locale && localeOf(path) !== locale) continue
    const slug = slugOf(path)
    if (!slug) continue
    counts[slug] = (counts[slug] ?? 0) + 1
  }
  return counts
}

const enCounts = countsFor(enModules)

/** slug -> status, for the given UI locale. English itself is always 'full'. */
export function homebrewLocalizationStatuses(
  locale: string,
): Record<string, HomebrewLocalizationStatus> {
  const statuses: Record<string, HomebrewLocalizationStatus> = {}
  const localeCounts = locale === 'en' ? enCounts : countsFor(otherLocaleModules, locale)
  for (const [slug, enCount] of Object.entries(enCounts)) {
    const count = localeCounts[slug] ?? 0
    statuses[slug] = count === 0 ? 'none' : count >= enCount ? 'full' : 'partial'
  }
  return statuses
}

/** ":dark-matter" / ":dark-matter:001" / ":against-the-wendigo" -> "dark-matter". */
export function homebrewSlugOf(tag: string): string | null {
  const parts = tag.split(':')
  return parts.length >= 2 && parts[1] ? parts[1] : null
}
