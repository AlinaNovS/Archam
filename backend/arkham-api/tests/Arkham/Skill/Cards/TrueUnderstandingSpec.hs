module Arkham.Skill.Cards.TrueUnderstandingSpec (spec) where

import Arkham.Ability.Types (Ability)
import Arkham.Constants (pattern AbilityInvestigate)
import Arkham.Investigate.Types
import Arkham.Skill.Cards qualified as Skills
import Arkham.Treachery.CardDefs.NightOfTheZealot.StrikingFear qualified as Treacheries
import TestImport.New

-- True Understanding (04153): "Commit only to a skill test from an ability
-- printed on a scenario card."
--
-- Regression coverage for #6186: 'getIsScenarioAbility' excluded only the basic
-- fight, evade and engage abilities (indices 100-102), so a basic investigate
-- (103) unwrapped to its bare LocationSource and read as the location's own
-- printed ability. A basic action is granted by the rules, not by the card it is
-- taken against, so it is not an ability printed on that card.

spec :: Spec
spec = describe "True Understanding" do
  it "cannot be committed to a basic investigate (#6186)" . gameTest $ \self -> do
    location <- testLocation & prop @"shroud" 2
    trueUnderstanding <- genCard Skills.trueUnderstanding
    self `addToHand` trueUnderstanding
    self `moveTo` location
    doInvestigate <- basicInvestigateOf self location
    self `useAbility` doInvestigate
    assertNotTarget trueUnderstanding.id

  it "can be committed to a test from an ability printed on the location" . gameTest $ \self -> do
    location <- testLocation & prop @"shroud" 2
    trueUnderstanding <- genCard Skills.trueUnderstanding
    self `addToHand` trueUnderstanding
    self `moveTo` location
    -- the same source card as above, but a printed ability's index rather than
    -- the basic action's
    investigateFrom self location (AbilitySource (LocationSource $ toId location) 1)
    assertTarget trueUnderstanding.id

  it "can be committed to a treachery's revelation test" . gameTest $ \self -> do
    location <- testLocation
    self `moveTo` location
    trueUnderstanding <- genCard Skills.trueUnderstanding
    self `addToHand` trueUnderstanding
    rottingRemains <- genEncounterCard Treacheries.rottingRemains
    run $ SetEncounterDeck (Deck [rottingRemains])
    run $ drawEncounterCard (toId self) (TestSource mempty)
    assertTarget trueUnderstanding.id

-- | The location's own basic investigate ability, as the UI would send it.
basicInvestigateOf :: HasCallStack => Investigator -> Location -> TestAppT Ability
basicInvestigateOf self location = do
  abilities <- self `getActionsFrom` location
  case find ((== AbilityInvestigate) . (.index)) abilities of
    Just ability -> pure ability
    Nothing -> error "no basic investigate ability on the test location"

-- | Investigate the location with an explicit skill test source.
investigateFrom :: Investigator -> Location -> Source -> TestAppT ()
investigateFrom self location source = do
  sid <- getRandom
  run
    $ Investigate
    $ MkInvestigate
      { investigateInvestigator = toId self
      , investigateLocation = toId location
      , investigateSkillType = SkillIntellect
      , investigateSource = source
      , investigateTarget = Nothing
      , investigateIsAction = False
      , investigatePayCost = False
      , investigateSkillTest = sid
      }
