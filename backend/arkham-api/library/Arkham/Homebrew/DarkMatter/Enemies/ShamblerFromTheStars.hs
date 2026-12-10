module Arkham.Homebrew.DarkMatter.Enemies.ShamblerFromTheStars (shamblerFromTheStars) where

import Arkham.Ability
import Arkham.Enemy.Import.Lifted
import Arkham.Helpers.Modifiers (ModifierType (..), modifySelect, modifySelf)
import Arkham.Homebrew.DarkMatter.CardDefs.Enemies qualified as Cards
import Arkham.Matcher
import Arkham.Placement

newtype ShamblerFromTheStars = ShamblerFromTheStars EnemyAttrs
  deriving anyclass IsEnemy
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

shamblerFromTheStars :: EnemyCard ShamblerFromTheStars
shamblerFromTheStars = enemy ShamblerFromTheStars Cards.shamblerFromTheStars

instance HasModifiersFor ShamblerFromTheStars where
  getModifiersFor (ShamblerFromTheStars a) = case a.placement of
    InThreatArea iid -> modifySelect a (not_ $ InvestigatorWithId iid) [CannotBeEngagedBy (EnemyWithId a.id)]
    _ -> modifySelf a [CannotBeEngaged]

instance HasAbilities ShamblerFromTheStars where
  getAbilities (ShamblerFromTheStars a) =
    extend a
      $ if toResultDefault False a.meta
        then
          [ playerLimit PerRound
              $ restricted a 1 (youExist $ at_ (locationWithEnemy a.id))
              $ forced
              $ ActivateAbility #after You AbilityIsActionAbility
          ]
        else [mkAbility a 2 $ silent $ ActivateAbility #when Anyone AbilityIsActionAbility]

instance RunMessage ShamblerFromTheStars where
  runMessage msg e@(ShamblerFromTheStars attrs) = runQueueT $ case msg of
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      engageEnemy iid attrs
      initiateEnemyAttack attrs (attrs.ability 1) iid
      pure e
    UseThisAbility _ (isSource attrs -> True) 2 ->
      pure . ShamblerFromTheStars $ attrs & setMeta True
    _ -> ShamblerFromTheStars <$> liftRunMessage msg attrs
