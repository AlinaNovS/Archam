module Arkham.Treachery.Cards.FinalRhapsodyAdvanced (finalRhapsodyAdvanced) where

import Arkham.ChaosToken
import Arkham.Helpers.ChaosToken (getModifiedChaosTokenFace)
import Arkham.I18n
import Arkham.Message.Lifted.Choose
import Arkham.Treachery.CardDefs.Standalone qualified as Cards
import Arkham.Treachery.Import.Lifted

newtype FinalRhapsodyAdvanced = FinalRhapsodyAdvanced TreacheryAttrs
  deriving anyclass (IsTreachery, HasModifiersFor, HasAbilities)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

finalRhapsodyAdvanced :: TreacheryCard FinalRhapsodyAdvanced
finalRhapsodyAdvanced = treachery FinalRhapsodyAdvanced Cards.finalRhapsodyAdvanced

instance RunMessage FinalRhapsodyAdvanced where
  runMessage msg t@(FinalRhapsodyAdvanced attrs) = runQueueT $ case msg of
    Revelation iid (isSource attrs -> True) -> do
      requestChaosTokens iid attrs 5
      pure t
    RequestedChaosTokens (isSource attrs -> True) (Just iid) tokens -> do
      let counts f = isSymbolChaosToken f && f `notElem` [#eldersign, #bless]
      damageCount <- count (any counts) <$> traverse getModifiedChaosTokenFace tokens
      if damageCount > 0
        then
          chooseOneM iid
            $ withI18n
            $ withVars ["damage" .= damageCount, "horror" .= damageCount]
            $ labeled "takeDamageAndHorror"
            $ assignDamageAndHorror iid attrs damageCount damageCount
        else continue_ iid
      resetChaosTokens attrs
      pure t
    _ -> FinalRhapsodyAdvanced <$> liftRunMessage msg attrs
