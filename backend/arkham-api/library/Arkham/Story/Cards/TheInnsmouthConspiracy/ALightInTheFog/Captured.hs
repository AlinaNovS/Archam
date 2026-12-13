module Arkham.Story.Cards.TheInnsmouthConspiracy.ALightInTheFog.Captured (captured) where

import Arkham.Location.CardDefs.TheInnsmouthConspiracy.ALightInTheFog qualified as Locations
import Arkham.Location.Grid
import Arkham.Scenarios.TheInnsmouthConspiracy.ALightInTheFog.Helpers (resolveCaptured)
import Arkham.Story.CardDefs.TheInnsmouthConspiracy.ALightInTheFog qualified as Cards
import Arkham.Story.Import.Lifted

newtype Captured = Captured StoryAttrs
  deriving anyclass (IsStory, HasModifiersFor, HasAbilities)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)

captured :: StoryCard Captured
captured = story Captured Cards.captured

instance RunMessage Captured where
  runMessage msg s@(Captured attrs) = runQueueT $ case msg of
    ResolveThisStory _ (is attrs -> True) -> do
      pure s
    ForInvestigator iid (ScenarioSpecific "captured" _) -> do
      removeFromGame attrs
      holdingCells <- placeLocationCardInGrid (Pos 5 1) Locations.holdingCells
      resolveCaptured iid holdingCells
      pure s
    _ -> Captured <$> liftRunMessage msg attrs
