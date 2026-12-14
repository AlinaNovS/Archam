module Main (main) where

import AH3e.MonsterMovementSpec qualified as MonsterMovement
import Test.Hspec (hspec)
import Prelude

main :: IO ()
main = hspec MonsterMovement.spec
