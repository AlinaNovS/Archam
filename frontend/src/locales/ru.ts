import base from '@/locales/ru/base.json'
import event from '@/locales/ru/event.json'
import log from '@/locales/ru/log.json'
import cards from '@/locales/ru/cards.json'
import label from '@/locales/ru/label.json'
import investigators from '@/locales/ru/investigators.json'
import campaignLog from '@/locales/ru/campaignLog.json'
import gameBoard from '@/locales/ru/gameBoard/gameBoard'
import xp from '@/locales/ru/xp.json'
import theLabyrinthsOfLunacyLog from '@/locales/ru/theLabyrinthsOfLunacy.json'
// Display-only names, looked up with te() and falling back to the engine's
// English (see arkham/scenarioNames.ts).
import scenarioNames from '@/locales/ru/scenarioNames.json'
import campaignNames from '@/locales/ru/campaignNames.json'

/* Per-campaign narrative scopes (nightOfTheZealot through theDrownedCity,
 * standalone, homebrew campaigns) are no longer listed here -- they are
 * discovered and lazy-loaded by locales/campaigns.ts when a game of that
 * campaign is opened, same as en.ts. Every ru/<scope>.ts and
 * ru/<scope>/index.ts file, plus every homebrew/*\/locales/ru/*.json file,
 * is picked up automatically; nothing here needs editing when one is added
 * or translated. */
export default {
  ...base,
  ...event,
  ...campaignLog,
  ...gameBoard,
  cards,
  investigators,
  label: { ...label, cards: cards['label'] },
  log,
  xp,
  scenarioNames,
  campaignNames,
  theLabyrinthsOfLunacy: theLabyrinthsOfLunacyLog,
}
