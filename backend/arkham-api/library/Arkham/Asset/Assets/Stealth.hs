module Arkham.Asset.Assets.Stealth (stealth) where

import Arkham.Ability
import Arkham.Action qualified as Action
import Arkham.Asset.Cards qualified as Cards
import Arkham.Asset.Import.Lifted
import Arkham.Matcher hiding (EnemyEvaded)
import Arkham.Modifier

newtype Stealth = Stealth AssetAttrs
  deriving anyclass (IsAsset, HasModifiersFor)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

stealth :: AssetCard Stealth
stealth = asset Stealth Cards.stealth

instance HasAbilities Stealth where
  getAbilities (Stealth attrs) = [evadeAbility attrs 1 (ActionCost 1 <> exhaust attrs) ControlsThis]

instance RunMessage Stealth where
  runMessage msg a@(Stealth attrs) = runQueueT $ case msg of
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      sid <- getRandom
      chooseEvadeEnemyEdit sid iid (attrs.ability 1) (setTarget attrs)
      pure a
    ChosenEvadeEnemy sid source@(isSource attrs -> True) eid -> do
      -- "disengage with it but do not exhaust it" -- the standard evasion does
      -- the disengage, DoNotExhaustEvaded suppresses only the exhaust
      skillTestModifiers sid source eid [EnemyEvade (-2), DoNotExhaustEvaded]
      pure a
    -- Resolved here, inside the skill test, rather than at AfterSkillTestEnds:
    -- the evasion has to go through the standard EnemyEvaded cascade for the
    -- SuccessfulEvadeEnemy windows to fire at all, and "I'll take that!" reads
    -- the live skill test besides. #6166
    Successful (Action.Evade, EnemyTarget eid) iid _ (isTarget attrs -> True) _ -> do
      whenMatch iid TurnInvestigator $ turnModifier iid attrs eid (CannotEngage iid)
      push $ EnemyEvaded iid eid
      pure a
    _ -> Stealth <$> liftRunMessage msg attrs
