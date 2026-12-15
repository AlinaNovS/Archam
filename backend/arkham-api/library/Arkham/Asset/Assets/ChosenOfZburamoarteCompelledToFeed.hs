module Arkham.Asset.Assets.ChosenOfZburamoarteCompelledToFeed (
  chosenOfZburamoarteCompelledToFeed,
) where

import Arkham.Ability
import Arkham.Asset.Cards.ChildrenOfBlood qualified as Cards
import Arkham.Asset.Import.Lifted
import Arkham.Campaigns.ChildrenOfBlood.Helpers (ownerTabooed, sealBloodOn)
import Arkham.ChaosToken
import Arkham.Helpers.ChaosToken (getModifiedChaosTokenFace)
import Arkham.Helpers.Modifiers
import Arkham.Helpers.SkillTest (withSkillTestSource)
import Arkham.Matcher hiding (RevealChaosToken)
import Arkham.Message.Lifted.Choose
import Arkham.Taboo

newtype ChosenOfZburamoarteCompelledToFeed = ChosenOfZburamoarteCompelledToFeed AssetAttrs
  deriving anyclass IsAsset
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

chosenOfZburamoarteCompelledToFeed :: AssetCard ChosenOfZburamoarteCompelledToFeed
chosenOfZburamoarteCompelledToFeed =
  asset ChosenOfZburamoarteCompelledToFeed Cards.chosenOfZburamoarteCompelledToFeed

instance HasModifiersFor ChosenOfZburamoarteCompelledToFeed where
  getModifiersFor (ChosenOfZburamoarteCompelledToFeed a) = do
    isTaboo <- ownerTabooed TabooListGrimoire12 a.owner
    modifyEach a [toTarget BloodToken]
      $ RevealAnotherChaosToken
      : [ChangeChaosTokenModifier (NegativeModifier 2) | isTaboo]
    for_ a.controller \iid ->
      modified_ a iid [SkillModifier #combat 1, SkillModifier #agility 1]

instance HasAbilities ChosenOfZburamoarteCompelledToFeed where
  getAbilities (ChosenOfZburamoarteCompelledToFeed a) =
    [ controlled
        a
        1
        (exists (EnemyAt YourLocation) <> exists (SealedOnInvestigator You #blood))
        $ FastAbility (exhaust a)
    ]

instance RunMessage ChosenOfZburamoarteCompelledToFeed where
  runMessage msg a@(ChosenOfZburamoarteCompelledToFeed attrs) = runQueueT $ case msg of
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      -- the release is printed as a cost, but ReleaseChaosTokensCost has no
      -- SealedOnInvestigator branch, so it is paid here ahead of the effect
      blood <- select $ SealedOnInvestigator (InvestigatorWithId iid) #blood
      for_ (headMay blood) unsealChaosToken
      enemies <- select $ enemyAtLocationWith iid
      chooseTargetM iid enemies $ nonAttackEnemyDamage (Just iid) (attrs.ability 1) 1
      healDamage iid (attrs.ability 1) 1
      doStep 1 msg
      pure a
    DoStep 1 (UseThisAbility iid (isSource attrs -> True) 1) -> do
      whenNone (SealedOnInvestigator (InvestigatorWithId iid) #blood) $ flipOver iid attrs
      pure a
    RevealChaosToken _ _ token -> do
      withSkillTestSource \_ -> do
        faces <- getModifiedChaosTokenFace token
        when (BloodToken `elem` faces)
          $ afterSkillTestQuiet
          $ for_ attrs.owner (`sealBloodOn` token)
      pure a
    Flip _ _ (isTarget attrs -> True) -> do
      push $ ReplaceAsset attrs.id Cards.chosenOfZburamoarteFightingTheHunger
      pure a
    _ -> ChosenOfZburamoarteCompelledToFeed <$> liftRunMessage msg attrs
