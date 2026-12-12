module Arkham.Asset.Assets.HeavyFursSpec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Event.Cards qualified as Events
import Arkham.Helpers.ChaosToken (getModifiedChaosTokenFace)
import Arkham.Matcher (ChaosTokenMatcher (AnyChaosToken, IsSymbol))
import TestImport.New

spec :: Spec
spec = describe "Heavy Furs" $ do
  it "reacts to a revealed symbol" . heavyFursFights False $ const useReaction

  it "is not offered once Snipe (1) resolves that symbol as a 0" . heavyFursFights True $ \furs -> do
    token <- selectJust AnyChaosToken
    getModifiedChaosTokenFace token `shouldReturn` [Zero]
    (token <=~> IsSymbol) `shouldReturn` False
    assertNoReactionOf furs

{- | Fight with a .45 Automatic and reveal a skull, optionally after playing
Snipe (1), which makes the symbols of that fight resolve as a 0.
-}
heavyFursFights :: Bool -> (AssetId -> TestAppT ()) -> IO ()
heavyFursFights withSnipe body = gameTest \self -> do
  enemy <- testEnemy & prop @"fight" 2 & prop @"health" 6
  location <- testLocation
  furs <- self `putAssetIntoPlay` Assets.heavyFurs
  fortyFiveAutomatic <- self `putAssetIntoPlay` Assets.fortyFiveAutomatic
  snipe <- genCard Events.snipe1
  withProp @"hand" [snipe] self
  self `moveTo` location
  enemy `spawnAt` location

  setChaosTokens [Skull]
  duringTurn self do
    when withSnipe $ self `playCard` snipe
    [doFight] <- self `getActionsFrom` fortyFiveAutomatic
    self `useAbility` doFight
    chooseTarget enemy
    startSkillTest
    body furs
