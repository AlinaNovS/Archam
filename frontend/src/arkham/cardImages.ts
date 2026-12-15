import { cardImg, imgsrc } from '@/arkham/helpers'
import {
  cardArtReference,
  customCardArt,
  customCardDef,
  customCardFaceKnown,
  customCardPortrait,
  isCustomCardCode,
} from '@/arkham/customCards'
import type { CardDef } from '@/arkham/types/CardDef'
import type { Game } from '@/arkham/types/Game'
import type { Source } from '@/arkham/types/Source'

/* A `Mutated<n>` / `Chained<n>` tag at the end of an art suffix, and the last
 * taboo list FFG printed alternate art for.
 *
 * Lists 1.5 - 2.5 each shipped a redrawn face per mutated card, so the tag
 * doubles as an art variant: `60318_Mutated21`. The Grimoire v1.2 list ships
 * none, so appending its tag asks the CDN for a picture that does not exist --
 * and a 404 blanks the whole magnifier, not just the variant (see `imgBroken`
 * in CardOverlay.vue). Those taboos are shown as a text panel instead.
 *
 * Matched at the end so a combined suffix keeps its other parts: an
 * investigator's art is `<code>_<class>_Mutated20`. */
const TABOO_ART_TAG = /_(?:Mutated|Chained)([^_]+)$/
const LAST_TABOO_LIST_WITH_ART = 25

/* Strip a taboo tag from `suffix` when no art was printed for that list; any
 * other suffix (a side letter, a class variant) passes through untouched. */
export function tabooSafeSuffix(suffix: string): string {
  const m = suffix.match(TABOO_ART_TAG)
  if (!m) return suffix
  const list = Number(m[1])
  const hasArt = Number.isInteger(list) && list <= LAST_TABOO_LIST_WITH_ART
  return hasArt ? suffix : suffix.slice(0, -m[0].length)
}

/* The art suffix for a `mutated`/`chained` tag off the wire, '' when it has no
 * art. Use this instead of concatenating the tag by hand. */
export function tabooArtSuffix(tag: string | null | undefined): string {
  return tag ? tabooSafeSuffix(`_${tag}`) : ''
}

export function cardArt(cardCode: string, suffix: string = ''): string {
  return `${cardCode.replace(/^c/, '')}${tabooSafeSuffix(suffix)}`
}

export function cardImage(cardCode: string, suffix: string = ''): string {
  return cardImg(cardArt(cardCode, suffix))
}

/* Acts, agendas, scenario reference cards and investigator cards are printed
 * landscape, and their art is stored that way. A portrait-shaped box letterboxes
 * the picture, which puts the card's rounded corners and `.card`'s box-shadow
 * around the empty space instead of around the card -- a landscape investigator
 * reads as a tall card with a stripe of art across it.
 *
 * Takes a CardDef `cardType` ("InvestigatorType") or an ArkhamDB `type_code`
 * ("investigator") so both sides of a picker can ask the same question. */
const SIDEWAYS_CARD_TYPES = ['act', 'agenda', 'scenario', 'investigator']

export function isSidewaysCardType(cardType: string | null | undefined): boolean {
  if (!cardType) return false
  return SIDEWAYS_CARD_TYPES.includes(cardType.replace(/Type$/, '').toLowerCase())
}

// A handful of acts and agendas end their id in a letter that disambiguates two
// printings rather than naming a side, so the generic strip-the-side rule below
// would resolve them onto a different card's front.
const RESOLVED_SIDE_OVERRIDES: Record<string, string> = {
  '03276a': '03276ab',
  '03276b': '03276bb',
  '03279a': '03279ab',
  '03279b': '03279bb',
}

// The side an act or agenda was resolved on as it advanced past. Ids carry the
// side as a trailing letter (a/c/e/g are fronts) and every printed back shares
// the same `…b` art — including the four-sided Threads of Fate acts, where side
// d reuses side b's image.
export function resolvedSideArt(art: string): string {
  const base = art.replace(/^c/, '')
  return RESOLVED_SIDE_OVERRIDES[base] ?? `${base.replace(/[aceg]$/, '')}b`
}

export function cardHasDistinctBack(card: CardDef): boolean {
  return !!(
    card.doubleSided
    || card.otherSide
    || ['ActType', 'AgendaType', 'ScenarioType', 'InvestigatorType'].includes(card.cardType)
  )
}

export function cardFaceImages(card: CardDef): { front: string; back: string | null } {
  const backPrimary = !!(
    card.doubleSided
    && card.otherSide
    && /b$/.test(card.art)
    && card.otherSide.replace(/^c/, '') === card.art.replace(/b$/, '')
  )

  const front = card.cardType === 'LocationType' && card.doubleSided
    ? cardImg(`${card.art}b`)
    : cardImg(backPrimary ? card.otherSide!.replace(/^c/, '') : card.art)

  let back: string | null = null
  if (backPrimary) back = cardImg(card.art)
  else if (card.otherSide) back = cardImg(card.otherSide.replace(/^c/, ''))
  else if (['ActType', 'AgendaType', 'ScenarioType', 'InvestigatorType'].includes(card.cardType)) {
    back = cardImg(`${card.art.replace(/a$/, '')}b`)
  } else if (card.cardType === 'LocationType' && card.doubleSided) back = cardImg(card.art)
  else if (card.doubleSided) back = cardImg(`${card.art.replace(/a$/, '')}b`)

  return { front, back }
}

/* Both of these read the portrait through `customCardPortrait`, which answers
 * from a full def when the registry holds one and from a portrait-only entry
 * otherwise -- so a game row can draw a face without having bought the card. */
export function customInvestigatorUsesCardPortrait(cardCode: string, suffix: string = ''): boolean {
  if (!isCustomCardCode(cardCode)) return false
  if (!customCardFaceKnown(cardCode)) return false
  if (customCardPortrait(cardCode, suffix)) return false
  /* No portrait of its own, so the row draws the card's face instead -- but
   * only if there is a face to draw. A def that has been deleted has neither,
   * and falls through to the placeholder the way it did when the answer to
   * "is there a def" was simply no. */
  return !!customCardArt(cardCode)
}

export function portraitImage(cardCode: string, suffix: string = ''): string {
  // A custom investigator carries its own portraits; there is nothing for it
  // under the portrait directory.
  if (isCustomCardCode(cardCode)) {
    const portrait = customCardPortrait(cardCode, suffix)
    // A slot may name a printed investigator rather than carry its own image,
    // which here means that investigator's portrait, not their card.
    const reference = cardArtReference(portrait)
    if (reference) return imgsrc(`portraits/${reference}.jpg`)
    if (portrait) return portrait
    return cardImg(cardArt(cardCode, suffix))
  }

  return imgsrc(`portraits/${cardArt(cardCode, suffix)}.jpg`)
}

// YithianForm, HomunculusForm, and ShatteredForm portraits use the
// investigator's own id (so each player keeps a distinct portrait), while every
// other form uses the underlying card code.
export function investigatorPortrait(
  game: Game,
  investigatorId: string,
  suffix: string = ''
): string {
  const player = game.investigators?.[investigatorId]
  const code = (player?.form.tag === 'YithianForm' || player?.form.tag === 'HomunculusForm' || player?.form.tag === 'ShatteredForm')
    ? investigatorId
    : (player?.cardCode ?? investigatorId)
  return portraitImage(code, suffix)
}

// Resolves an in-game Source to the art code used for its card image.
// Returns null when the source has no associated card art or the referenced
// entity is no longer in play.
export function sourceCardCode(source: Source, game: Game): string | null {
  if (source.sourceTag === 'ProxySource') return sourceCardCode(source.source, game)

  if (source.tag === 'AbilitySource') {
    const [inner] = source.contents as unknown as [Source, number]
    return sourceCardCode(inner, game)
  }

  if (source.tag === 'LocationSource') {
    const location = game.locations[source.contents as string]
    if (!location) return null
    return cardArt(location.cardCode, location.revealed ? '' : 'b')
  }

  if (source.tag === 'AssetSource') {
    const asset = game.assets[source.contents as string]
    if (!asset) return null
    if (asset.flipped) {
      if (asset.cardCode === 'c90052') return '90052b'
      return null
    }
    return cardArt(asset.cardCode, tabooArtSuffix(asset.mutated))
  }

  if (source.tag === 'TreacherySource') {
    const treachery = game.treacheries[source.contents as string]
    return treachery ? cardArt(treachery.cardCode) : null
  }

  if (source.tag === 'EnemySource') {
    const enemy = game.enemies[source.contents as string]
    if (!enemy) return null
    return cardArt(enemy.cardCode, enemy.flipped ? 'b' : '')
  }

  if (source.tag === 'EventSource') {
    const event = game.events[source.contents as string]
    if (!event) return null
    return cardArt(event.cardCode, tabooArtSuffix(event.mutated))
  }

  if (source.tag === 'InvestigatorSource') {
    return cardArt(source.contents as string)
  }

  if (source.tag === 'AgendaSource') {
    const id = source.contents as string
    const agenda = game.agendas[id]
    if (!agenda) return id.replace(/^c/, '')
    if (agenda.flipped) {
      if (['c03276a', 'c03279a'].includes(agenda.id)) {
        return `${agenda.id.replace(/^c/, '')}b`
      }
      return `${agenda.id.replace(/^c/, '').replace(/a$/, '')}b`
    }
    return agenda.id.replace(/^c/, '')
  }

  if (source.tag === 'ActSource') {
    return (source.contents as string).replace(/^c/, '')
  }

  return null
}
