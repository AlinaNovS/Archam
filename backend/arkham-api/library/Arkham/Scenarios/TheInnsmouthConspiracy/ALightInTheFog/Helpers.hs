module Arkham.Scenarios.TheInnsmouthConspiracy.ALightInTheFog.Helpers where

import Arkham.Campaigns.TheInnsmouthConspiracy.Helpers
import Arkham.Campaigns.TheInnsmouthConspiracy.Memory
import Arkham.Classes.HasQueue
import Arkham.Classes.Query
import Arkham.Helpers.GameValue
import Arkham.Helpers.Query (getLead)
import Arkham.I18n
import Arkham.Id
import Arkham.Matcher
import Arkham.Message (Message (ForInvestigator, GainClues, ScenarioSpecific))
import Arkham.Message.Lifted
import Arkham.Message.Lifted.Choose
import Arkham.Message.Lifted.Placement
import Arkham.Prelude
import Arkham.Source
import Arkham.Text
import Arkham.Window qualified as Window
import Data.Function (on)
import Data.List (nubBy)

scenarioI18n :: (HasI18n => a) -> a
scenarioI18n a = campaignI18n $ scope "aLightInTheFog" a

captured :: ReverseQueue m => InvestigatorId -> m ()
captured iid = push $ ForInvestigator iid $ ScenarioSpecific "captured" Null

{- | Captured!'s effect. The story resolves it for the first capture and Holding
Cells for every later one ("from now on, whenever an investigator is captured,
resolve this same effect"), so it lives here rather than in either card.

The investigator is removed from their location before being placed, so an enemy
engaged with them disengages and stays behind -- enemies cannot enter Holding
Cells. The @disengageEnemy@ pushes have to precede @place@: @DisengageEnemy@
re-homes a threat-area enemy to the engaged investigator's /current/ location.
-}
resolveCaptured :: ReverseQueue m => InvestigatorId -> LocationId -> m ()
resolveCaptured iid holdingCells = do
  assets <- select $ assetControlledBy iid <> #hand
  for_ assets $ returnToHand iid
  enemies <- select $ enemyEngagedWith iid
  for_ enemies (disengageEnemy iid)
  place iid holdingCells
  for_ enemies enemyCheckEngagement
  checkWhen $ Window.ScenarioEvent "captured" (Just iid) (toJSON iid)

floodBottommost_ :: ReverseQueue m => Int -> m ()
floodBottommost_ = void . floodBottommost

floodBottommost :: ReverseQueue m => Int -> m Bool
floodBottommost n' = do
  x <- selectCount CanHaveFloodLevelIncreased
  if x < n'
    then pure False
    else do
      go (-3) n'
      pure True
 where
  go _ 0 = pure ()
  go row n = do
    ls <- select $ LocationInRow row <> CanHaveFloodLevelIncreased
    if length ls > n
      then do
        lead <- getLead
        chooseNM lead n $ targets ls increaseThisFloodLevel
      else do
        for_ ls increaseThisFloodLevel
        go (row + 1) (n - length ls)

data Flashback = Flashback12 | Flashback13

flashback :: ReverseQueue m => InvestigatorId -> Flashback -> m ()
flashback iid f = case f of
  Flashback12 -> do
    scenarioI18n $ story $ i18nWithTitle "flashback12"
    recoverMemory AConversationWithMrMoore
    tokens <-
      nubBy ((==) `on` (.face))
        . sort
        <$> select @ChaosTokenMatcher (oneOf [#cultist, #tablet, #elderthing])
    focusChaosTokens tokens \unfocus -> do
      chooseOneM iid do
        withI18n $ questionLabeled "removeTokenForRemainderOfCampaign"
        targets tokens $ removeChaosToken . (.face)
      push unfocus
    lead <- getLead
    push . GainClues lead ScenarioSource =<< perPlayer 1
  Flashback13 -> do
    scenarioI18n $ story $ i18nWithTitle "flashback13"
    recoverMemory TheLifecycleOfADeepOne
    tokens <-
      nubBy ((==) `on` (.face))
        . sort
        <$> select @ChaosTokenMatcher (oneOf [#cultist, #tablet, #elderthing])
    focusChaosTokens tokens \unfocus -> do
      chooseOneM iid do
        withI18n $ questionLabeled "removeTokenForRemainderOfCampaign"
        targets tokens $ removeChaosToken . (.face)
      push unfocus
