import base from '@/locales/ru/base.json'
import { homebrewMessages } from '@/locales/homebrew'
import event from '@/locales/ru/event.json'
import log from '@/locales/ru/log.json'
import cards from '@/locales/ru/cards.json'
import label from '@/locales/ru/label.json'
import investigators from '@/locales/ru/investigators.json'
import campaignLog from '@/locales/ru/campaignLog.json'
import nightOfTheZealot from '@/locales/ru/nightOfTheZealot'
import theDunwichLegacy from '@/locales/ru/theDunwichLegacy'
import thePathToCarcosa from '@/locales/ru/thePathToCarcosa'
import theForgottenAge from '@/locales/ru/theForgottenAge'
import theCircleUndone from '@/locales/ru/theCircleUndone'
import theDreamEaters from '@/locales/ru/theDreamEaters'
import theInnsmouthConspiracy from '@/locales/ru/theInnsmouthConspiracy'
import edgeOfTheEarth from '@/locales/ru/edgeOfTheEarth'
import theScarletKeys from '@/locales/ru/theScarletKeys'
import theFeastOfHemlockVale from '@/locales/ru/theFeastOfHemlockVale'
import theDrownedCity from '@/locales/ru/theDrownedCity'
import brethrenOfAsh from '@/locales/ru/brethrenOfAsh'
import standalone from '@/locales/ru/standalone'
import theLabyrinthsOfLunacyLog from '@/locales/ru/theLabyrinthsOfLunacy.json'
import gameBoard from '@/locales/ru/gameBoard/gameBoard'
import xp from '@/locales/ru/xp.json'

export default
  { ...base
  , ...event
  , ...campaignLog
  , ...gameBoard
  , cards
  , investigators
  , label: { ...label, cards: cards["label"] }
  , log
  , xp
  , nightOfTheZealot
  , theDunwichLegacy
  , thePathToCarcosa
  , theForgottenAge
  , returnToTheForgottenAge: theForgottenAge
  , theCircleUndone
  , theDreamEaters
  , theInnsmouthConspiracy
  , edgeOfTheEarth
  , theScarletKeys
  , theFeastOfHemlockVale
  , theDrownedCity
  , brethrenOfAsh
  , ...homebrewMessages('ru')
  , standalone
  , theLabyrinthsOfLunacy: theLabyrinthsOfLunacyLog
  }
