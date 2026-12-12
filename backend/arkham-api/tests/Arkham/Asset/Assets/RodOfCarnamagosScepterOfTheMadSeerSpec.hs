module Arkham.Asset.Assets.RodOfCarnamagosScepterOfTheMadSeerSpec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Enemy.Types (Enemy)
import Arkham.Event.Cards qualified as Events
import Arkham.Investigator.Cards qualified as Investigators
import Arkham.Matcher
import Arkham.Placement
import TestImport.New

spec :: Spec
spec = describe "Rod of Carnamagos" do
  it "attaches a Rot for a revealed curse token"
    . jimUsesTheRod [CurseToken, Zero, Zero, Zero, Zero]
    $ \enemy -> do
      click "continue past the revealed tokens"
      attachedRots enemy `shouldReturn` 1

  it "attaches a Rot when Jim Culver resolves an elder sign as a curse token"
    . jimUsesTheRod [ElderSign, Zero, Zero, Zero, Zero]
    $ \enemy -> do
      clickLabel "$label.resolveAsCurse"
      click "continue past the revealed tokens"
      attachedRots enemy `shouldReturn` 1

  it "attaches nothing when Jim takes the elder sign as printed"
    . jimUsesTheRod [ElderSign, Zero, Zero, Zero, Zero]
    $ \enemy -> do
      clickLabel "$label.resolveAsElderSign"
      click "continue past the revealed tokens"
      attachedRots enemy `shouldReturn` 0

attachedRots :: Enemy -> TestAppT Int
attachedRots enemy = selectCount $ EventWithPlacement $ AttachedToEnemy (toId enemy)

{- | Parallel Jim exhausts Rod of Carnamagos against a non-Elite enemy, revealing the given
five chaos tokens. The level-1 card picks a bonded Rot at random, so only one is bonded.
-}
jimUsesTheRod :: [ChaosTokenFace] -> (Enemy -> TestAppT ()) -> IO ()
jimUsesTheRod tokens body = gameTestWith Investigators.jimCulverParallel \self -> do
  enemy <- testEnemy
  location <- testLocation
  rod <- self `putAssetIntoPlay` Assets.rodOfCarnamagosScepterOfTheMadSeer
  rot <- genCard Events.abyssalRot
  withProp @"bonded" [rot] self
  self `moveTo` location
  enemy `spawnAt` location

  setChaosTokens tokens
  duringTurn self do
    [useRod] <- self `getActionsFrom` rod
    self `useAbility` useRod
    chooseTarget enemy
    body enemy
