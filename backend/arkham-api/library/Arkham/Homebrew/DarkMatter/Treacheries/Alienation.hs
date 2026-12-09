module Arkham.Homebrew.DarkMatter.Treacheries.Alienation (alienation) where

import Arkham.Ability
import Arkham.Action qualified as Action
import Arkham.Helpers.Modifiers (ModifierType (..), inThreatAreaGets)
import Arkham.Helpers.SkillTest.Lifted (investigateEdit_)
import Arkham.Homebrew.DarkMatter.CardDefs.Treacheries qualified as Cards
import Arkham.Location.Types (Field (LocationShroud))
import Arkham.Matcher
import Arkham.Projection
import Arkham.Treachery.Import.Lifted

newtype Alienation = Alienation TreacheryAttrs
  deriving anyclass IsTreachery
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

alienation :: TreacheryCard Alienation
alienation = treachery Alienation Cards.alienation

instance HasModifiersFor Alienation where
  getModifiersFor (Alienation a) = for_ a.inThreatAreaOf \iid -> do
    shroud <-
      selectOne (locationWithInvestigator iid) >>= maybe (pure 0) (fieldWithDefault 0 LocationShroud)
    inThreatAreaGets a [HandSize (negate shroud)]

instance HasAbilities Alienation where
  getAbilities (Alienation a) = [investigateAbility a 1 mempty OnSameLocation]

instance RunMessage Alienation where
  runMessage msg t@(Alienation attrs) = runQueueT $ case msg of
    Revelation iid (isSource attrs -> True) -> do
      placeInThreatArea attrs iid
      pure t
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      sid <- getRandom
      investigateEdit_ sid iid (attrs.ability 1) (setTarget attrs)
      pure t
    Successful (Action.Investigate, _) iid _ (isTarget attrs -> True) _ -> do
      toDiscardBy iid (attrs.ability 1) attrs
      pure t
    _ -> Alienation <$> liftRunMessage msg attrs
