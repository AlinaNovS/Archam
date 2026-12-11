module Arkham.Asset.Assets.WitherSpec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Enemy.Types (Enemy)
import Arkham.Investigator.Cards qualified as Investigators
import Arkham.Modifier
import TestImport.New

spec :: Spec
spec = describe "Wither" $ context "parallel Jim's elder sign" $ do
  it "weakens the attacked enemy when the elder sign is resolved as a skull" . jimAttacksWithWither $ \enemy -> do
    clickLabel "$label.resolveAsSkull"
    getModifiers enemy `shouldContainM` [EnemyFightWithMin (-1) (Min 1)]

  it "leaves the enemy alone when the elder sign is resolved as itself" . jimAttacksWithWither $ \enemy -> do
    clickLabel "$label.resolveAsElderSign"
    getModifiers enemy `shouldNotContainM` [EnemyFightWithMin (-1) (Min 1)]

-- | Parallel Jim attacks with Wither, stopping at his elder sign's resolve-as choice.
jimAttacksWithWither :: (Enemy -> TestAppT ()) -> IO ()
jimAttacksWithWither body = gameTestWith Investigators.jimCulverParallel \self -> do
  enemy <- testEnemy & prop @"fight" 3 & prop @"health" 6
  location <- testLocation
  wither <- self `putAssetIntoPlay` Assets.wither
  self `moveTo` location
  enemy `spawnAt` location

  setChaosTokens [ElderSign]
  [fight] <- self `getActionsFrom` wither
  self `useAbility` fight
  chooseTarget enemy
  startSkillTest
  body enemy
