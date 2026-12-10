module Arkham.Enemy.Cards.TheCircleUndone.TheSecretName.BrownJenkin (brownJenkin) where

import Arkham.Ability
import Arkham.Enemy.CardDefs.TheCircleUndone.TheSecretName qualified as Cards
import Arkham.Enemy.Import.Lifted
import Arkham.Helpers.Message qualified as Msg
import Arkham.Helpers.Message.Discard.Lifted (discardCardsEdit, discardThen)
import Arkham.Helpers.Modifiers
import Arkham.Matcher
import Arkham.Trait (Trait (Creature))

newtype BrownJenkin = BrownJenkin EnemyAttrs
  deriving anyclass IsEnemy
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

brownJenkin :: EnemyCard BrownJenkin
brownJenkin = enemy BrownJenkin Cards.brownJenkin

instance HasModifiersFor BrownJenkin where
  getModifiersFor (BrownJenkin attrs) =
    modifySelect attrs (ReadyEnemy <> EnemyWithTrait Creature) [EnemyFight 2]

instance HasAbilities BrownJenkin where
  getAbilities (BrownJenkin x) =
    extend1 x
      $ restricted x 1 (thisExists x ReadyEnemy <> exists (at_ (locationWithEnemy x) <> HandWith AnyCards))
      $ forced
      $ PhaseEnds #when #enemy

instance RunMessage BrownJenkin where
  runMessage msg e@(BrownJenkin attrs) = runQueueT $ case msg of
    UseThisAbility _ (isSource attrs -> True) 1 -> do
      selectEach (investigator_ $ at_ (locationWithEnemy attrs)) \iid -> do
        cards <-
          select
            $ inHandOf NotForPlay iid
            <> not_ HiddenInHandCard
            <> CardWithoutModifier CannotLeaveYourHand
        mDraw <- Msg.drawCardsIfCan iid (attrs.ability 1) (length cards)
        discardCardsEdit iid (attrs.ability 1) cards \d -> d {discardThen = mDraw}
      pure e
    _ -> BrownJenkin <$> liftRunMessage msg attrs
