module Arkham.Event.Events.Transfiguration2 (transfiguration2) where

import Arkham.CampaignLogKey
import Arkham.Event.Cards qualified as Cards
import Arkham.Event.Import.Lifted
import Arkham.Helpers.Log
import Arkham.Homebrew.Defs qualified as Homebrew
import Arkham.Investigator.Cards (allInvestigatorCards)
import Arkham.Investigator.Types (InvestigatorForm (..))
import Arkham.Matcher
import Arkham.Name

newtype Transfiguration2 = Transfiguration2 EventAttrs
  deriving anyclass (IsEvent, HasModifiersFor, HasAbilities)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

transfiguration2 :: EventCard Transfiguration2
transfiguration2 = event Transfiguration2 Cards.transfiguration2

instance RunMessage Transfiguration2 where
  runMessage msg e@(Transfiguration2 attrs) = runQueueT $ case msg of
    PlayThisEvent iid (is attrs -> True) -> do
      inPlay <- selectMap unInvestigatorId $ IncludeEliminated Anyone
      unavailable <-
        ((inPlay <>) .)
          . (<>)
          <$> getSomeRecordSet KilledInvestigators
          <*> getSomeRecordSet DrivenInsaneInvestigators
      let
        self = unInvestigatorId iid
        allCards = toList allInvestigatorCards
        -- Your own seat bans your own card, not your own name: a Chapter 2 or
        -- parallel version is a different investigator card (Dexter Drake 07004
        -- vs 12010), and "another investigator card" allows it. The name ban
        -- still covers everyone else, where two printings of one name are the
        -- same unique investigator.
        unavailableOthers = filter (/= self) unavailable
        names = map toName $ filter (any (`elem` unavailableOthers) . (.cardCodes)) allCards
        -- bonded investigator cards (Resolute Hank Samson, The Lost
        -- Homunculus) are not collection choices
        bonded = ["10016a", "10016b", "11068b"]
        -- allInvestigatorCards folds in homebrew investigator cards, which are not
        -- in anybody's collection and must not change what this card offers.
        canBeChosen card =
          and
            [ toName card `notElem` names
            , -- every printing of your own card, art promos included
              self `notElem` card.cardCodes
            , card.cardCode `notElem` bonded
            , card.cardCode `notMember` Homebrew.investigatorsMap
            ]
        cards = filter canBeChosen allCards

      chooseOneM iid do
        for_ cards \card -> do
          cardLabeled card $ push $ SetInvestigatorForm iid $ TransfiguredForm card.cardCode
      pure e
    _ -> Transfiguration2 <$> liftRunMessage msg attrs
