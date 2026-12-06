module Arkham.Game.UndoStepsSpec (spec) where

import Api.Handler.Arkham.Undo (stepsToRevert)
import Arkham.Prelude
import Test.Hspec

-- The rows are identified by their step number alone, which is all the
-- selection looks at.
revert :: Int -> Int -> [Int] -> [Int]
revert = stepsToRevert id

spec :: Spec
spec = describe "multi-step undo step selection" do
  -- \| Regression for #6148.
  --
  --  An undo no longer deletes the steps it reverts -- a redo returns through
  --  them -- so they sit above the game's cursor until discardRedo drops them.
  --  The selection used to be "every step above the target" with no upper bound,
  --  so after one undo the next multi-step undo folded those already-reverted
  --  rows back into the patch and applied their reversal twice.
  --
  --  patchValueWithRecovery skips an op whose path no longer resolves instead of
  --  failing, so nothing complained: an `add` back into an array just inserted
  --  its value a second time. A Where Doom Awaits act deck ended up holding the
  --  same act 2 card twice, after which advancing act 2 only re-seated act 2.
  it "excludes redo rows left above the cursor" do
    -- Cursor at 7 after an undo; 8 and 9 are redo rows, already reverted.
    revert 4 7 [9, 8, 7, 6, 5, 4, 3] `shouldBe` [7, 6, 5]

  it "reverts every step above the target when there are no redo rows" do
    revert 4 7 [7, 6, 5, 4, 3] `shouldBe` [7, 6, 5]

  it "orders newest first, whatever order the rows arrive in" do
    revert 4 7 [5, 7, 6] `shouldBe` [7, 6, 5]

  it "never returns the same step twice" do
    revert 4 7 [7, 6, 6, 5, 5, 5] `shouldBe` [7, 6, 5]

  it "excludes the target itself" do
    revert 7 9 [9, 8, 7] `shouldBe` [9, 8]

  it "excludes the initial step, which cannot be redone" do
    revert 0 2 [2, 1, 0] `shouldBe` [2, 1]

  it "reverts nothing when the target is already the cursor" do
    revert 7 7 [9, 8, 7, 6] `shouldBe` []
