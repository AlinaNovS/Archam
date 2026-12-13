module Arkham.Asset.Assets.ShardOfYchlechtOtherworldlyRemnantSpec (spec) where

import Arkham.Asset.Cards qualified as Assets
import Arkham.CampaignLogKey (recorded, toCampaignLogKey)
import Arkham.Campaigns.TheDrownedCity.Key (TheDrownedCityKey (DiscoveredGlyphs))
import Arkham.Enemy.CardDefs.TheDrownedCity.StarSpawn qualified as Enemies
import Arkham.Helpers.Message qualified as Helpers
import Arkham.Placement (Placement (InThreatArea))
import Arkham.Treachery.CardDefs.TheDrownedCity.AlienMachinery qualified as Treacheries
import TestImport.New

-- Infernal Machinery is an encounter card, so 'drawsCard' refuses it ("Can not
-- put encounter card on top of investigator deck"). Its revelation only places
-- it, and the modifier keys on that placement, so create it there directly.
inThreatAreaOf :: Investigator -> TestAppT ()
inThreatAreaOf self = do
  card <- genCard Treacheries.infernalMachinery
  run =<< Helpers.createTreacheryAt_ card (InThreatArea self.id)

spec :: Spec
spec = describe "Shard of Y'ch'lecht" do
  -- "You may ignore the first attack made against you by a Star Spawn or Deep
  -- One enemy each round" prints no icon, so it is a constant ability and
  -- Infernal Machinery's "you cannot trigger abilities on Glyph or Artifact
  -- cards" has nothing to reach (#6228).
  it "ignores a Star Spawn's attack even with Infernal Machinery in your threat area" . gameTest $ \self -> do
    location <- testLocation
    enemy <- testEnemyWithDef Enemies.starSpawnObserver id
    shard <- self `putAssetIntoPlay` Assets.shardOfYchlecht

    self `moveTo` location
    enemy `spawnAt` location
    inThreatAreaOf self

    enemy `attacks` self
    -- The offer is the regression: with the Hazard out, this window held no
    -- choices at all and the attack resolved without asking.
    useConstantReactionOf shard
    self.damage `shouldReturn` 0
    self.horror `shouldReturn` 0

  -- The other direction: the printed [reaction] on the same card IS a triggered
  -- ability, so Infernal Machinery must still block it.
  it "does not offer the printed reaction while Infernal Machinery is in your threat area" . gameTest $ \self -> do
    run
      $ RecordSetInsert (toCampaignLogKey DiscoveredGlyphs)
      $ map (recorded . String) ["B", "X", "O", "K"]
    location <- testLocation
    elsewhere <- testLocation
    enemy <- testEnemyWithDef Enemies.starSpawnObserver id
    shard <- self `putAssetIntoPlay` Assets.shardOfYchlecht

    self `moveTo` location
    enemy `spawnAt` elsewhere

    -- Control, so the assertion below cannot pass just because the glyph
    -- criterion is unmet in a test game.
    withRewind do
      run $ EnemyMove (toId enemy) (toId location)
      useReactionOf shard
      enemy.exhausted `shouldReturn` True

    inThreatAreaOf self
    run $ EnemyMove (toId enemy) (toId location)
    assertNoAbilityOf shard
    enemy.exhausted `shouldReturn` False

  -- "the FIRST attack ... each round": the MaxPer limit is spent by the first use.
  it "is offered only on the first Star Spawn attack each round" . gameTest $ \self -> do
    location <- testLocation
    observer <- testEnemyWithDef Enemies.starSpawnObserver id
    coral <- testEnemyWithDef Enemies.coralStarSpawn id
    shard <- self `putAssetIntoPlay` Assets.shardOfYchlecht

    self `moveTo` location
    observer `spawnAt` location
    coral `spawnAt` location

    observer `attacks` self
    useConstantReactionOf shard

    {- Every accepted answer pushes 'ClearUI' on the server (Arkham.Message), but
    'chooseOptionMatching' does not, and 'assertNoAbilityOf' reads gameQuestion.
    Without this the window answered above is still published, and the assertion
    below reads *its* label rather than the second attack's empty window. -}
    run ClearUI

    coral `attacks` self
    assertNoAbilityOf shard
