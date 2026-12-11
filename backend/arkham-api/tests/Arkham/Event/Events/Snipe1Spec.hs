module Arkham.Event.Events.Snipe1Spec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Enemy.Types (Enemy)
import Arkham.Event.Cards qualified as Events
import Arkham.Helpers.ChaosToken (getModifiedChaosTokenFace)
import Arkham.Matcher (ChaosTokenMatcher (AnyChaosToken))
import TestImport.New

spec :: Spec
spec = describe "Snipe (1)" $ do
  it "resolves the sniped fight's [auto_fail] as a 0" . snipeTurn $ \self gun _ enemy -> do
    fightWith self gun enemy
    (getModifiedChaosTokenFace =<< selectJust AnyChaosToken) `shouldReturn` [Zero]
    assertPassedSkillTest
    applyResults
    enemy.damage `shouldReturn` 2

  it "does not apply to a second Firearm fight in the same turn" . snipeTurn $ \self gun _ enemy -> do
    fightWith self gun enemy
    applyResults
    fightWith self gun enemy
    assertFailedSkillTest

  it "is not spent by a fight with a non-Firearm weapon" . snipeTurn $ \self gun machete enemy -> do
    fightWith self machete enemy
    applyResults
    fightWith self gun enemy
    assertPassedSkillTest

{- | Play Snipe (1) on a turn with a .45 Automatic and a Machete in play, against
an enemy with 2 fight, with an [auto_fail] as the only token in the bag. Snipe
treats that token as a "0", so a sniped fight passes (3 combat + 1 from the .45
against 2 fight) and an unsniped one auto-fails.
-}
snipeTurn :: (Investigator -> AssetId -> AssetId -> Enemy -> TestAppT ()) -> IO ()
snipeTurn body = gameTest \self -> do
  withProp @"combat" 3 self
  enemy <- testEnemy & prop @"fight" 2 & prop @"health" 10
  location <- testLocation
  gun <- self `putAssetIntoPlay` Assets.fortyFiveAutomatic
  machete <- self `putAssetIntoPlay` Assets.machete
  snipe <- genCard Events.snipe1
  withProp @"hand" [snipe] self
  self `moveTo` location
  enemy `spawnAt` location

  setChaosTokens [AutoFail]
  duringTurn self do
    self `playCard` snipe
    body self gun machete enemy

fightWith :: HasCallStack => Investigator -> AssetId -> Enemy -> TestAppT ()
fightWith self weapon enemy = do
  [doFight] <- self `getActionsFrom` weapon
  self `useAbility` doFight
  chooseTarget enemy
  startSkillTest
