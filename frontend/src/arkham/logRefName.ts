import { cardArt } from '@/arkham/cardImages'
import { cardName } from '@/arkham/cardDetails'
import { customCardDef, isCustomCardCode } from '@/arkham/customCards'
import { localizedScenarioName } from '@/arkham/scenarioNames'
import { globalT } from '@/locales/i18n'
import type { useDbCardStore } from '@/stores/dbCards'
import type { LogRef } from '@/arkham/types/GameLog'

export type DbCards = ReturnType<typeof useDbCardStore>

/* The name to show for a log ref.
 *
 * The card database wins over the name the server sent. The narrator reads only
 * messages, so it often has no name to send and puts the card code in `name` as
 * a fallback. Resolving here is also better where the server does have a name:
 * this one is localized, and it follows a card whose identity changed after the
 * entry was written.
 *
 * Lives here rather than in LogPart.vue because the transcript export renders
 * the same entries to text, and a second copy of this would drift.
 *
 * Takes only the two fields it reads, not a whole 'LogRef', so a caller holding
 * just a card code can name it without inventing the rest of a log entry --
 * resourceProhibitions.ts names a modifier's source that way.
 */
export function logRefName(
  ref: Pick<LogRef, 'cardCode' | 'name'> & Partial<LogRef>,
  dbCards: DbCards,
): string {
  /* A scenario ref's `cardCode` is actually the scenario's own id (see
   * `entityRef`/`scenarioRef` on the backend, which repurpose the field to
   * carry the live entity's id alongside its display name) -- not a real
   * card code, so the generic card-database lookup below would never match
   * it and always fall through to the raw English `ref.name` it was built
   * from. Resolve it through the same scenarioNames.json the rest of the
   * UI uses instead. */
  if (ref.kind === 'RefScenario' && ref.cardCode) {
    const i18n = globalT()
    if (i18n) return localizedScenarioName(ref.cardCode, ref.name, i18n.t, i18n.te)
  }
  if (ref.cardCode) {
    /* A custom card is in nobody's ArkhamDB index — look it up in the local
     * registry instead, or a custom investigator renders as its '*'-prefixed
     * code. */
    if (isCustomCardCode(ref.cardCode)) {
      /* `cardName` checks the box's own `cardNames.json` override (and the
       * official DB for a homebrew card official content later translated)
       * before falling back to the English CardDef -- a bare `def.name.title`
       * read skipped all of that and always printed English. */
      const def = customCardDef(ref.cardCode)
      if (def) return cardName(def)
    } else {
      /* cardArt() strips the 'c' the engine prefixes onto a card code; the
       * store is keyed without it, as Question.vue and useCardOptions do. */
      const code = cardArt(ref.cardCode)
      /* An act, agenda or double-sided card carries its side as a trailing
       * letter (03047a), which ArkhamDB does not record separately -- the index
       * is keyed on the bare 03047. getDbCard already tries an added 'a' for
       * split-card fronts, so the missing direction is stripping one. Without
       * this the log printed the raw code: "takes 1 damage from c03047a". */
      const card = dbCards.getDbCard(code) ?? dbCards.getDbCard(code.replace(/[a-h]$/, ''))
      /* A face-down chip has to name the face that is showing. The database's
       * `name` is the revealed side of a two-sided location, so resolving by
       * code alone would call an unrevealed Back Hall Doorway "VIP Area" --
       * the mirror of the bug the server side had, and a spoiler besides. */
      if (ref.faceDown && card?.back_name) return card.back_name
      if (card?.name) return card.name
    }
    return ref.name
  }
  /* No code at all (a legacy campaign-log record names its card by title):
   * the localized database can still answer by English name, with or without
   * the subtitle the title carries. */
  const byName = dbCards.getCardName(ref.name)
  if (byName !== ref.name) return byName
  const bare = ref.name.split(': ')[0] ?? ref.name
  const bareName = dbCards.getCardName(bare)
  return bareName !== bare ? bareName : ref.name
}
