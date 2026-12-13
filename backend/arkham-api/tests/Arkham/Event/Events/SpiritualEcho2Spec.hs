module Arkham.Event.Events.SpiritualEcho2Spec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.Event.Cards qualified as Events
import Arkham.Location.Types (revealedL)
import Arkham.Matcher
import Arkham.Placement
import TestImport.New

spec :: Spec
spec = describe "Spiritual Echo (2)" do
  -- #6227: two copies attached to different locations each grant AsIfAt, and both
  -- grants are live at the same time -- temporaryModifiers brackets each one across
  -- the whole echoed resolution, and the outer copy's own echo opens the "after you
  -- activate" window the inner copy reacts to. AsIfAt used to be read with headMay
  -- over a list ordered by random EffectId, so the inner echo resolved at the OUTER
  -- copy's location whenever that UUID happened to sort first.
  it "echoes at the inner copy's location when two copies nest (#6227)" . gameTest $ \self -> do
    withProp @"willpower" 5 self
    (farLocation, hereLocation) <-
      testConnectedLocations (revealedL .~ True) (revealedL .~ True)
    updateProp @"shroud" 0 farLocation
    updateProp @"shroud" 0 hereLocation
    updateProp @"clues" 2 farLocation
    updateProp @"clues" 2 hereLocation

    sixthSense <- self `putAssetIntoPlay` Assets.sixthSense
    gainResources self 5
    setChaosTokens [Zero]

    farEchoCard <- genCard Events.spiritualEcho2
    hereEchoCard <- genCard Events.spiritualEcho2
    addToHand self farEchoCard
    addToHand self hereEchoCard

    -- One copy on each location. Attachments persist, so this is its own turn and
    -- the next turn has a full three actions for the investigation.
    duringTurn self do
      self `moveTo` farLocation
      playCard self farEchoCard
      self `moveTo` hereLocation
      playCard self hereEchoCard

    farEcho <- selectJust $ EventWithPlacement (AttachedToLocation $ toId farLocation)
    hereEcho <- selectJust $ EventWithPlacement (AttachedToLocation $ toId hereLocation)

    duringTurn self do
      [investigateAction] <- self `getActionsFrom` sixthSense
      self `useAbility` investigateAction
      startSkillTest
      applyResults

      -- The outer echo repeats the investigation at its own location, which is the
      -- one being stood on, so this much was never in doubt.
      useReactionOf hereEcho
      startSkillTest
      applyResults

      -- The inner echo, triggered from the window the outer echo's copy opened. Its
      -- own location must win over the outer grant that is still bracketed open.
      useReactionOf farEcho
      startSkillTest
      applyResults

    self.clues `shouldReturn` 3
    hereLocation.clues `shouldReturn` 0
    farLocation.clues `shouldReturn` 1
