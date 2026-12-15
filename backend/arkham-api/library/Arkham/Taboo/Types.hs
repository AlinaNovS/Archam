{-# LANGUAGE TemplateHaskell #-}

module Arkham.Taboo.Types where

import Arkham.Card.CardCode
import Arkham.Prelude
import Data.Aeson.TH

data TabooList
  = TabooList15
  | TabooList16
  | TabooList18
  | TabooList19
  | TabooList20
  | TabooList21
  | TabooList22
  | TabooList23
  | TabooList24
  | TabooList25
  | TabooListGrimoire12
  deriving stock (Show, Eq, Ord, Data)

{- | Upstream list ids, as ArkhamDB and arkham.build number them on a decklist's
@taboo_id@.

__11 is a guess.__ Lists 1-10 are confirmed against published decklists; the
Chapter Two list printed in Arkham Grimoire v1.2 had no upstream id at the time
this was written, and 11 is only the next unused number. If upstream publishes it
under a different id, change the mapping here -- nothing else keys off it, and
'Arkham.Taboo' never sees the id at all.
-}
fromTabooId :: Maybe Int -> Maybe TabooList
fromTabooId = \case
  Just 1 -> Just TabooList15
  Just 2 -> Just TabooList16
  Just 3 -> Just TabooList18
  Just 4 -> Just TabooList19
  Just 5 -> Just TabooList20
  Just 6 -> Just TabooList21
  Just 7 -> Just TabooList22
  Just 8 -> Just TabooList23
  Just 9 -> Just TabooList24
  Just 10 -> Just TabooList25
  Just 11 -> Just TabooListGrimoire12
  _ -> Nothing

$(deriveJSON (defaultOptions {tagSingleConstructors = True}) ''TabooList)

{- | What The List of Taboos prints about one card, and the list it is printed on.

The entry rides on the card *definition* rather than on a card in play: it is
static per card code, so the single-card endpoint can serve it and the client can
cache it. Whether it actually applies is a property of the *instance* -- a game is
played under one list or none -- so a consumer shows the text only when the
instance's list is at or past 'tabooEntryList'. The lists are cumulative
('tabooListModify' falls through to the previous one), which is exactly what that
@>=@ expresses.

This is deliberately not a @CardDef@ field: the text is derived from the card code
and nothing in the engine reads it, so storing it would put a display string into
every save and every action diff for no gain.
-}
data TabooEntry = TabooEntry
  { tabooEntryList :: TabooList
  , tabooEntryText :: Text
  }
  deriving stock (Show, Eq, Data)

instance ToJSON TabooEntry where
  toJSON e = object ["list" .= tabooEntryList e, "text" .= tabooEntryText e]

instance FromJSON TabooEntry where
  parseJSON = withObject "TabooEntry" \o -> TabooEntry <$> o .: "list" <*> o .: "text"

-- | The entry for the first of a def's card codes that has one (alternate printings included).
tabooEntry :: [CardCode] -> Maybe TabooEntry
tabooEntry = asum . map tabooEntryFor

{- | The printed wording of every taboo entry, quoted from the list it appears on.

Only the Grimoire v1.2 list is covered. Lists 1.5-2.5 surface instead as swapped card art, which is
what the @Mutated@/@Chained@ tags on a card are for; Chapter Two has no taboo art,
so it is shown as text. Adding wording for an older list is additive and safe --
the art swap and this panel are independent.
-}
tabooEntryFor :: CardCode -> Maybe TabooEntry
tabooEntryFor = \case
  -- Arkham Grimoire v1.2, Chained / Unchained
  "12082" -> listGrimoire12 "Chained – +2 experience." -- Scrape By
  -- Arkham Grimoire v1.2, Mutated
  "13093a" -> listGrimoire12 chosenOfZburamoarte
  "13093b" -> listGrimoire12 chosenOfZburamoarte
  "60362" -> listGrimoire12 marcusSengstacke
  "60370" -> listGrimoire12 outTheDoor
  "60373" -> listGrimoire12 outTheDoor
  "60375" -> listGrimoire12 marcusSengstacke
  "60563" -> listGrimoire12 "Mutated – This card no longer has the fast keyword." -- Glassing
  _ -> Nothing
 where
  listGrimoire12 = Just . TabooEntry TabooListGrimoire12
  outTheDoor = "Mutated – This card no longer has a wild skill icon."
  marcusSengstacke =
    "Mutated – This card’s Forced ability now reads: “Forced – After you fail a skill test:\
    \ Either exhaust Marcus Sengstacke or deal 1 horror to him.”"
  chosenOfZburamoarte =
    "Mutated – Both of this card’s constant abilities now read “–2” instead of “–1”\
    \ for blood tokens."
