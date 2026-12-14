module AH3e.MonsterMovementSpec (spec) where

import AH3e.Engine
import AH3e.Game
import AH3e.Message
import AH3e.Prelude
import AH3e.Types.Board
import AH3e.Types.Ids
import AH3e.Types.State
import Data.Map.Strict qualified as Map
import Test.Hspec

{- | Three spaces in a line -- here, middle, unstable -- which is the smallest board
that can tell "moved one space toward the unstable space" from "did not move".
-}
line :: Board
line =
  emptyBoard
    { spaces = Map.fromList [(s, blankSpace s) | s <- [here, middle, unstable]]
    , borders =
        Map.fromList
          [ (here, Map.singleton middle Nothing)
          , (middle, Map.fromList [(here, Nothing), (unstable, Nothing)])
          , (unstable, Map.singleton middle Nothing)
          ]
    }
 where
  blankSpace sid = Space sid "test space" LocationSpace Nothing 0 0 []

here, middle, unstable :: SpaceId
here = "here"
middle = "middle"
unstable = "unstable"

investigator :: InvestigatorId
investigator = "test-investigator"

acolyte :: CardId
acolyte = CardId 1

-- | An investigator standing at 'here', engaged with the monster under test.
engagedWith :: CardCode -> Game
engagedWith code =
  (emptyGame [PlayerId 1] 0 defaultOptions)
    { board = line
    , unstableSpace = Just unstable
    , status = InProgress
    , phase = ActionPhase
    , investigators = Map.singleton investigator standing
    , cards = Map.singleton acolyte code
    , monsters = Map.singleton acolyte (Monster acolyte here (Engaged [investigator]) 0 [] Nothing)
    }
 where
  standing = newInvestigator investigator (PlayerId 1) & #space ?~ here

-- | Runs the queue to its next stop and hands back the monster under test.
runFor :: Game -> [Message] -> IO Monster
runFor g msgs = case runEngine g {queue = msgs} of
  Left e -> fail ("engine stopped: " <> show e)
  Right g' -> maybe (fail "the monster left play") pure (Map.lookup acolyte g'.monsters)

spec :: Spec
spec = describe "a monster's move after an evade" do
  it "crawls the Ghoul Acolyte one space toward the unstable space" do
    {- "After you evade this monster, it moves one space toward the unstable space."
    The evade exhausts it, so this is the regression guard for the exhausted monster
    being refused its move. -}
    m <- runFor (engagedWith "ghoul-acolyte") [EvadedMonster investigator acolyte]
    m.space `shouldBe` middle

  it "leaves the Ghoul Acolyte exhausted, and so not engaged on arrival" do
    -- 433.3: an exhausted monster does not engage investigators in its space
    m <- runFor (engagedWith "ghoul-acolyte") [EvadedMonster investigator acolyte]
    m.state `shouldBe` Exhausted

  it "does not move a monster whose text says nothing about moving" do
    m <- runFor (engagedWith "hybrid-thug") [EvadedMonster investigator acolyte]
    (m.space, m.state) `shouldBe` (here, Exhausted)
