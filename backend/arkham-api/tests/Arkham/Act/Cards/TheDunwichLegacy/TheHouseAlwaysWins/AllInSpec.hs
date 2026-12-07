module Arkham.Act.Cards.TheDunwichLegacy.TheHouseAlwaysWins.AllInSpec (spec) where

import Arkham.Act (lookupAct)
import Arkham.Act.CardDefs.TheDunwichLegacy.TheHouseAlwaysWins qualified as Acts
import Arkham.Act.Sequence
import Arkham.Act.Types (Act, Field (..))
import Arkham.Entities qualified as Entities
import Arkham.Projection
import TestImport.New

{- | "If each undefeated investigator has resigned, advance." The criterion is
'AllUndefeatedInvestigatorsResigned', which is only true once no uneliminated
investigator is left -- so the investigator who resolves the Objective is always
an eliminated one.

'PayCostFinished' once gated the ability body on whether the payer was
eliminated at all, rather than on whether paying had eliminated them, which made
every act and agenda carrying this criterion unfirable: the Objective was
offered, the (empty) cost was paid, and 'UseCardAbility' was never pushed, so the
act never flipped and the window re-offered the same lone choice forever. Eight
reports, and the games that ran the loop out recorded NoResolution (#6152).
-}
spec :: Spec
spec = describe "All In" do
  it "advances when the last undefeated investigator resigns" . scenarioTest "02062" $ \self -> do
    act <- realAct Acts.allIn
    pushAndRun $ Resign (toId self)

    -- The resign chain sets the flag before 'Do (InvestigatorResigned)' runs, so
    -- the Objective below is resolved by an investigator already marked eliminated.
    -- If this stops holding the test no longer covers the regression.
    field InvestigatorIsEliminated (toId self) `shouldReturn` True

    resolveForcedAbility
    field ActSequence (toId act) `shouldReturn` Sequence 3 B
    field ActFlipped (toId act) `shouldReturn` True

-- | Put a real act entity into play the way a scenario's act deck would.
realAct :: CardDef -> TestAppT Act
realAct def = do
  card <- genCard def
  let actId' = ActId (toCardCode card)
      act' = either (error . show) id $ lookupAct actId' 1 (toCardId card)
  overTest $ entitiesL . Entities.actsL %~ insertEntity act'
  pure act'
