module Arkham.Location.Cards.TheCircleUndone.TheWagesOfSin.HereticsGravesSpectral_172 (hereticsGravesSpectral_172) where

import Arkham.Ability
import Arkham.Card
import Arkham.GameValue
import Arkham.Helpers
import Arkham.Helpers.Location
import Arkham.Helpers.Scenario
import Arkham.Location.CardDefs.TheCircleUndone.TheWagesOfSin qualified as Cards
import Arkham.Location.CardDefs.TheCircleUndone.TheWagesOfSin qualified as Locations
import Arkham.Location.Import.Lifted
import Arkham.Matcher
import Arkham.Scenario.Types (Field (..))
import Arkham.Scenarios.TheCircleUndone.TheWagesOfSin.Helpers
import Arkham.Trait (Trait (Witch))

newtype HereticsGravesSpectral_172 = HereticsGravesSpectral_172 LocationAttrs
  deriving anyclass (IsLocation, HasModifiersFor)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

hereticsGravesSpectral_172 :: LocationCard HereticsGravesSpectral_172
hereticsGravesSpectral_172 = location HereticsGravesSpectral_172 Cards.hereticsGravesSpectral_172 4 (Static 0)

instance HasAbilities HereticsGravesSpectral_172 where
  getAbilities (HereticsGravesSpectral_172 a) =
    extendRevealed
      a
      [ mkAbility a 1
          $ forced
          $ IfEnemyDefeated #after Anyone ByAny
          $ enemyAt (toId a)
          <> EnemyWithTrait Witch
      , scenarioI18n $ hauntedI "hereticsGravesSpectral_172.haunted" a 2
      ]

instance RunMessage HereticsGravesSpectral_172 where
  runMessage msg l@(HereticsGravesSpectral_172 attrs) = runQueueT $ case msg of
    FlipThis (isTarget attrs -> True) -> do
      swapLocation attrs =<< genCard Locations.hereticsGraves_172
      pure l
    UseThisAbility _ (isSource attrs -> True) 1 -> do
      -- We normally want to avoid this, but we need to target the correct deck
      cards <- scenarioFieldMap ScenarioEncounterDeck (take 2 . unDeck)
      addToEncounterDiscard cards
      pure l
    UseThisAbility _ (isSource attrs -> True) 2 -> do
      enemies <- select $ EnemyWithTrait Witch
      pushAll [HealDamage (toTarget enemy) (attrs.ability 2) 1 | enemy <- enemies]
      pure l
    _ -> HereticsGravesSpectral_172 <$> liftRunMessage msg attrs
