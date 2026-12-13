module Arkham.Asset.Assets.ShardOfYchlechtOtherworldlyRemnant (shardOfYchlecht) where

import Arkham.Ability
import Arkham.Asset.Cards qualified as Cards
import Arkham.Asset.Import.Lifted hiding (EnemyAttacks)
import Arkham.Campaigns.TheDrownedCity.Helpers
import Arkham.Helpers.Window (enteringEnemy, getAttackDetails)
import Arkham.I18n
import Arkham.Matcher
import Arkham.Trait (Trait (DeepOne, StarSpawn))

newtype ShardOfYchlechtOtherworldlyRemnant = ShardOfYchlechtOtherworldlyRemnant AssetAttrs
  deriving anyclass IsAsset
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

shardOfYchlecht :: AssetCard ShardOfYchlechtOtherworldlyRemnant
shardOfYchlecht = asset ShardOfYchlechtOtherworldlyRemnant Cards.shardOfYchlecht

instance HasModifiersFor ShardOfYchlechtOtherworldlyRemnant where
  getModifiersFor (ShardOfYchlechtOtherworldlyRemnant a) = artifactModifiers a

starSpawnOrDeepOneTraits :: [Trait]
starSpawnOrDeepOneTraits = [StarSpawn, DeepOne]

starSpawnOrDeepOne :: EnemyMatcher
starSpawnOrDeepOne = mapOneOf EnemyWithTrait starSpawnOrDeepOneTraits

instance HasAbilities ShardOfYchlechtOtherworldlyRemnant where
  getAbilities (ShardOfYchlechtOtherworldlyRemnant a) =
    [ -- Printed with no icon, so a constant ability: a "cannot trigger
      -- abilities" effect (Infernal Machinery) must not reach it, which is what
      -- 'ConstantReaction' says. "the FIRST attack ... each round" takes both
      -- guards: the limit stops a second use, and the history stops a use on a
      -- later attack once you have declined the first.
      -- 'HistoryEnemiesAttackedBy' is written in PerformEnemyAttack, i.e. after
      -- this window, so the attack in flight is never in it.
      cardI18n (withI18nTooltip "shardOfYchlecht.ignoreAttack")
        $ limited (MaxPer Cards.shardOfYchlecht PerRound 1)
        $ controlled
          a
          1
          (not_ $ HasHistory #round You $ HistoryOneOf (map AttackedByEnemyWithTrait starSpawnOrDeepOneTraits))
        $ ConstantReaction
          "Ignore this attack"
          (EnemyAttacks #when You (CancelableEnemyAttack AnyEnemyAttack) starSpawnOrDeepOne)
          Free
    , -- Only usable once the glyphs naming this ability have been translated.
      cardI18n (withI18nTooltip "shardOfYchlecht.exhaustEnemy")
        $ controlled a 2 (glyphsAllKnown "BXOK")
        $ triggered (EnemyEntersYourLocation #when starSpawnOrDeepOne) (exhaust a)
    , artifactAbility a 3
    ]

instance RunMessage ShardOfYchlechtOtherworldlyRemnant where
  runMessage msg a@(ShardOfYchlechtOtherworldlyRemnant attrs) = runQueueT $ case msg of
    UseCardAbility _iid (isSource attrs -> True) 1 (getAttackDetails -> details) _ -> do
      cancelAttack attrs details
      pure a
    UseCardAbility _iid (isSource attrs -> True) 2 (enteringEnemy -> eid) _ -> do
      exhaustThis eid
      pure a
    UseThisAbility iid (isSource attrs -> True) 3 -> do
      handOffArtifact iid attrs
      pure a
    _ -> ShardOfYchlechtOtherworldlyRemnant <$> liftRunMessage msg attrs
