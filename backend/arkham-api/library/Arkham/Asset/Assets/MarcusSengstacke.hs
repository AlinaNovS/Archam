module Arkham.Asset.Assets.MarcusSengstacke (marcusSengstacke) where

import Arkham.Ability
import Arkham.Asset.Cards qualified as Cards
import Arkham.Asset.Import.Lifted
import Arkham.Helpers.Modifiers (ModifierType (..), controllerGets)
import Arkham.I18n
import Arkham.Matcher
import Arkham.Message.Lifted.Choose
import Arkham.Taboo

newtype MarcusSengstacke = MarcusSengstacke AssetAttrs
  deriving anyclass IsAsset
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

marcusSengstacke :: AssetCard MarcusSengstacke
marcusSengstacke = ally MarcusSengstacke Cards.marcusSengstacke (1, 2)

instance HasModifiersFor MarcusSengstacke where
  getModifiersFor (MarcusSengstacke a) = controllerGets a [UpkeepResources 1]

instance HasAbilities MarcusSengstacke where
  getAbilities (MarcusSengstacke a) =
    [controlled_ a 1 $ forced $ SkillTestResult #after You AnySkillTest #failure]

instance RunMessage MarcusSengstacke where
  runMessage msg a@(MarcusSengstacke attrs) = runQueueT $ case msg of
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
    _ -> MarcusSengstacke <$> liftRunMessage msg attrs
