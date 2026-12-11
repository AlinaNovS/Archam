module Arkham.Asset.Assets.Armageddon4Spec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Asset.Types (Asset, AssetAttrs (..))
import Arkham.Calculation
import Arkham.Enemy.Types qualified as Enemy
import Arkham.Investigator.Cards qualified as Investigators
import Arkham.Placement
import Arkham.Token
import TestImport.New

spec :: Spec
spec = describe "Armageddon (4)" $ do
  it "triggers on a revealed curse token"
    . gameTestWith Investigators.jimCulverParallel
    $ \self -> do
      location <- testLocation
      self `moveTo` location
      enemy <- testEnemyWith ((Enemy.healthL ?~ Fixed 6) . (Enemy.fightL ?~ Fixed 1))
      enemy `spawnAt` location
      armageddon <- armageddon4WithCharges self 3

      setChaosTokens [CurseToken]
      [fight] <- self `getActionsFrom` armageddon
      self `useAbility` fight
      chooseTarget enemy
      startSkillTest

      clickLabel "$cards.label.armageddon4.placeCharge"
      (toId armageddon).charges `shouldReturn` 3

  -- #6201: parallel Jim's elder sign attaches a ChaosTokenFaceModifier rather than
  -- rewriting the token, so a handler reading the PRINTED face never saw the curse.
  it "triggers when Jim Culver resolves an elder sign as a curse token"
    . gameTestWith Investigators.jimCulverParallel
    $ \self -> do
      location <- testLocation
      self `moveTo` location
      enemy <- testEnemyWith ((Enemy.healthL ?~ Fixed 6) . (Enemy.fightL ?~ Fixed 1))
      enemy `spawnAt` location
      armageddon <- armageddon4WithCharges self 3

      setChaosTokens [ElderSign]
      [fight] <- self `getActionsFrom` armageddon
      self `useAbility` fight
      chooseTarget enemy
      startSkillTest

      clickLabel "$label.resolveAsCurse"
      clickLabel "$cards.label.armageddon4.placeCharge"
      (toId armageddon).charges `shouldReturn` 3

armageddon4WithCharges :: Investigator -> Int -> TestAppT Asset
armageddon4WithCharges self n =
  testAssetWithDef
    Assets.armageddon4
    (\attrs -> attrs {assetPlacement = InPlayArea (toId self), assetTokens = singletonMap Charge n})
    self
