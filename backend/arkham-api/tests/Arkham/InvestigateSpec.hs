module Arkham.InvestigateSpec (spec) where

import Arkham.GameEnv (getSkillTestId)
import Arkham.Message.Lifted qualified as Lifted
import Arkham.Projection
import TestImport.New

{- | 'mkInvestigate' reads the investigator's location with 'fieldJust', which is
'fromJustNote' -- a hard error, not a Nothing. An investigator can lose their
location mid-ability: Words of Set (4) costs 1 horror, Dreams of R'lyeh had cut
Amanda's sanity to 5, and paying defeated her, so the body investigated from a
location she no longer had and the game locked (#6138).

An investigator who is not on a location cannot investigate, so the shared
helpers skip it rather than throwing.
-}
spec :: Spec
spec = describe "investigate" do
  it "does nothing for an investigator who has no location" . scenarioTest "02062" $ \self -> do
    pushAndRun $ Resign (toId self)
    field InvestigatorLocation (toId self) `shouldReturn` Nothing

    sid <- getRandom
    runQueueT $ Lifted.investigate sid (toId self) (TestSource mempty)
    runMessages

    getSkillTestId `shouldReturn` Nothing

  it "still investigates for an investigator who is on a location" . scenarioTest "02062" $ \self -> do
    location <- testLocation
    self `moveTo` location

    sid <- getRandom
    runQueueT $ Lifted.investigate sid (toId self) (TestSource mempty)
    runMessages

    getSkillTestId `shouldReturn` Just sid
