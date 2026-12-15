module Arkham.Asset.Assets.MarcusSengstacke2 (marcusSengstacke2) where

import Arkham.Ability
import Arkham.Asset.Cards qualified as Cards
import Arkham.Asset.Import.Lifted
import Arkham.Helpers.Modifiers (ModifierType (..), controllerGets)
import Arkham.I18n
import Arkham.Matcher
import Arkham.Message.Lifted.Choose
import Arkham.Taboo

newtype MarcusSengstacke2 = MarcusSengstacke2 AssetAttrs
  deriving anyclass IsAsset
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

marcusSengstacke2 :: AssetCard MarcusSengstacke2
marcusSengstacke2 = ally MarcusSengstacke2 Cards.marcusSengstacke2 (1, 3)

instance HasModifiersFor MarcusSengstacke2 where
  getModifiersFor (MarcusSengstacke2 a) = controllerGets a [UpkeepResources 1]

instance HasAbilities MarcusSengstacke2 where
  getAbilities (MarcusSengstacke2 a) =
    [controlled_ a 1 $ forced $ SkillTestResult #after You AnySkillTest #failure]

instance RunMessage MarcusSengstacke2 where
  runMessage msg a@(MarcusSengstacke2 attrs) = runQueueT $ case msg of
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      -- Taboo 2.6 turns the flat horror into a choice. An exhausted Marcus can
      -- only take the horror, but the ask is still made rather than skipped.
      if tabooed TabooListGrimoire12 attrs
        then chooseOneM iid do
          when attrs.ready $ cardI18n $ labeled "marcusSengstacke.exhaust" $ exhaustThis attrs
          cardI18n
            $ labeled "marcusSengstacke.dealHorror"
            $ dealAssetHorror attrs.id (attrs.ability 1) 1
        else dealAssetHorror attrs.id (attrs.ability 1) 1
      pure a
    _ -> MarcusSengstacke2 <$> liftRunMessage msg attrs
