module Arkham.Story.Cards.TheInnsmouthConspiracy.ALightInTheFog.CapturedSpec (spec) where

import Arkham.Location.CardDefs.TheInnsmouthConspiracy.ALightInTheFog qualified as Locations
import Arkham.Matcher (locationIs)
import Arkham.Placement
import Arkham.Story.CardDefs.TheInnsmouthConspiracy.ALightInTheFog qualified as Stories
import TestImport.New

-- #6218. Captured! prints "Remove the captured investigator from their location
-- ... Place the captured investigator in Holding Cells", and Holding Cells
-- prints "Enemies cannot enter or spawn at Holding Cells", so an enemy engaged
-- at the moment of capture is left standing where the investigator was.
--
-- The story resolves the first capture and Holding Cells every later one ("from
-- now on, whenever an investigator is captured, resolve this same effect").
-- Holding Cells disengaged; the story did not, so the first captured
-- investigator dragged their enemy into a location enemies cannot enter.
spec :: Spec
spec = describe "Captured!" do
  it "leaves an enemy engaged with the captured investigator behind" . gameTest $ \self -> do
    location <- testLocation
    self `moveTo` location

    enemy <- testEnemy
    enemy `spawnAt` location
    run $ EnemyEngageInvestigator (toId enemy) (toId self)
    self.engagedEnemies `shouldReturn` [toId enemy]

    card <- genCard Stories.captured
    run $ StoryMessage $ PlaceStory card Global
    run $ ForInvestigator (toId self) (ScenarioSpecific "captured" Null)

    holdingCells <- selectJust $ locationIs Locations.holdingCells
    self.location `shouldReturn` Just holdingCells
    enemy.location `shouldReturn` Just (toId location)
    self.engagedEnemies `shouldReturn` []
