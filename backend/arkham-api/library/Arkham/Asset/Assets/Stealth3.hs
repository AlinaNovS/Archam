module Arkham.Asset.Assets.Stealth3 (stealth3) where

import Arkham.Ability
import Arkham.Action qualified as Action
import Arkham.Asset.Cards qualified as Cards
import Arkham.Asset.Import.Lifted
import Arkham.Evade
import Arkham.Helpers.Modifiers (ModifierType (..), maybeModified_)
import Arkham.Helpers.SkillTest (getSkillTestSource, getSkillTestTarget)
import Arkham.Matcher hiding (DuringTurn, EnemyEvaded)

newtype Stealth3 = Stealth3 AssetAttrs
  deriving anyclass IsAsset
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

stealth3 :: AssetCard Stealth3
stealth3 = asset Stealth3 Cards.stealth3

instance HasAbilities Stealth3 where
  getAbilities (Stealth3 attrs) =
    [ wantsSkillTest AnySkillTest
        $ controlledAbility attrs 1 (DuringTurn You)
        $ FastAbility' (exhaust attrs) #evade
    ]

instance HasModifiersFor Stealth3 where
  getModifiersFor (Stealth3 a) =
    getSkillTestTarget >>= \case
      Just (ProxyTarget (EnemyTarget eid) _) ->
        maybeModified_ a eid do
          source <- MaybeT getSkillTestSource
          guard $ isAbilitySource a 1 source
          -- "disengage with it but do not exhaust it" -- the standard evasion
          -- does the disengage, this suppresses only the exhaust
          pure [EnemyEvade (-2), DoNotExhaustEvaded]
      _ -> pure mempty

instance RunMessage Stealth3 where
  runMessage msg a@(Stealth3 attrs) = runQueueT $ case msg of
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      sid <- getRandom
      pushM $ setTarget attrs <$> mkChooseEvade sid iid (attrs.ability 1)
      pure a
    -- Resolved here, inside the skill test, rather than at AfterSkillTestEnds:
    -- the evasion has to go through the standard EnemyEvaded cascade for the
    -- SuccessfulEvadeEnemy windows to fire at all, and "I'll take that!" reads
    -- the live skill test besides. #6166
    Successful (Action.Evade, EnemyTarget eid) iid _ (isTarget attrs -> True) _ -> do
      whenMatch iid TurnInvestigator $ turnModifier iid attrs eid (CannotEngage iid)
      push $ EnemyEvaded iid eid
      pure a
    _ -> Stealth3 <$> liftRunMessage msg attrs
