module Arkham.Event.Events.Snipe1 (snipe1, snipe1Effect, Snipe1 (..)) where

import Arkham.Action (Action (Fight))
import Arkham.ChaosToken
import Arkham.Classes.HasGame (HasGame)
import Arkham.Effect.Import
import Arkham.Event.Cards qualified as Cards
import Arkham.Event.Import.Lifted
import Arkham.Helpers.Modifiers (ModifierType (..), modifySelectMaybe)
import Arkham.Helpers.SkillTest (getSkillTestAction, getSkillTestSource)
import Arkham.Matcher

newtype Snipe1 = Snipe1 EventAttrs
  deriving anyclass (IsEvent, HasModifiersFor, HasAbilities)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

snipe1 :: EventCard Snipe1
snipe1 = event Snipe1 Cards.snipe1

instance RunMessage Snipe1 where
  runMessage msg e@(Snipe1 attrs) = runQueueT $ case msg of
    PlayThisEvent iid (is attrs -> True) -> do
      createCardEffect Cards.snipe1 Nothing attrs iid
      pure e
    _ -> Snipe1 <$> liftRunMessage msg attrs

newtype Snipe1Effect = Snipe1Effect EffectAttrs
  deriving anyclass (HasAbilities, IsEffect)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

snipe1Effect :: EffectArgs -> Snipe1Effect
snipe1Effect = cardEffect Snipe1Effect Cards.snipe1

-- | The one fight action Snipe applies to, and so also the one that spends it.
isSnipedFight :: HasGame m => m Bool
isSnipedFight =
  isJust <$> runMaybeT do
    Fight <- MaybeT getSkillTestAction
    aid <- MaybeT $ join . fmap (.asset) <$> getSkillTestSource
    guardM $ lift $ aid <=~> oneOf @AssetMatcher [#firearm, #ranged]

instance HasModifiersFor Snipe1Effect where
  getModifiersFor (Snipe1Effect attrs) = do
    -- the ORIGINAL face: a select on the face this modifier rewrites oscillates
    let faces = mapOneOf ChaosTokenOriginalFaceIs [Skull, Cultist, Tablet, ElderThing, AutoFail]
    modifySelectMaybe attrs faces \_ -> do
      guardM $ lift isSnipedFight
      pure [ChaosTokenFaceModifier [Zero]]

instance RunMessage Snipe1Effect where
  runMessage msg e@(Snipe1Effect attrs) = runQueueT $ case msg of
    EndTurn iid | attrs.target == toTarget iid -> disableReturn e
    SkillTestEnds _ iid _ | attrs.target == toTarget iid -> do
      whenM isSnipedFight (disable attrs)
      pure e
    _ -> Snipe1Effect <$> liftRunMessage msg attrs
