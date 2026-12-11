module Arkham.Asset.Assets.Armageddon4Spec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Investigator.Cards qualified as Investigators
import TestImport.New

spec :: Spec
spec = describe "Armageddon (4)" $ do
  it "triggers on a revealed curse token" . jimFightsWithArmageddon4 [CurseToken] $ \armageddon -> do
    clickLabel "$cards.label.armageddon4.placeCharge"
    armageddon.charges `shouldReturn` 3

  it "triggers when Jim Culver resolves an elder sign as a curse token"
    . jimFightsWithArmageddon4 [ElderSign]
    $ \armageddon -> do
      clickLabel "$label.resolveAsCurse"
      clickLabel "$cards.label.armageddon4.placeCharge"
      armageddon.charges `shouldReturn` 3

-- | Parallel Jim spends a charge on Armageddon (4) to fight, stopping once the token is revealed.
jimFightsWithArmageddon4 :: [ChaosTokenFace] -> (AssetId -> TestAppT ()) -> IO ()
jimFightsWithArmageddon4 tokens body = gameTestWith Investigators.jimCulverParallel \self -> do
  enemy <- testEnemy & prop @"fight" 1 & prop @"health" 6
  location <- testLocation
  armageddon <- self `putAssetIntoPlay` Assets.armageddon4
  self `moveTo` location
  enemy `spawnAt` location

  setChaosTokens tokens
  [fight] <- self `getActionsFrom` armageddon
  self `useAbility` fight
  chooseTarget enemy
  startSkillTest
  body armageddon
