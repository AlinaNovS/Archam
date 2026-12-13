module Arkham.Story.CardDefs.MachinationsThroughTime where

import Arkham.Story.CardDefs.Import

aBitterRivalry :: CardDef
aBitterRivalry =
  victory 1
    $ doubleSided
    $ addTrait Machination
    $ story "87033" "A Bitter Rivalry" MachinationsThroughTime

aNobleLegacyFuture :: CardDef
aNobleLegacyFuture =
  victory 1 $ doubleSided $ story "87024" "A Noble Legacy (Future)" MachinationsThroughTime

aNobleLegacyPast :: CardDef
aNobleLegacyPast =
  victory 0 $ doubleSided $ story "87006" "A Noble Legacy (Past)" MachinationsThroughTime

aNobleLegacyPresent :: CardDef
aNobleLegacyPresent =
  victory 0 $ doubleSided $ story "87015" "A Noble Legacy (Present)" MachinationsThroughTime

anomaliesInSpacetime :: CardDef
anomaliesInSpacetime =
  victory 1
    $ doubleSided
    $ addTrait Plot
    $ story "87038" "Anomalies in Spacetime" MachinationsThroughTime

mobTroubles :: CardDef
mobTroubles =
  victory 1 $ doubleSided $ addTrait Plot $ story "87039" "Mob Troubles" MachinationsThroughTime

redeemAFormerColleague :: CardDef
redeemAFormerColleague =
  victory 1
    $ doubleSided
    $ addTrait Machination
    $ story "87034" "Redeem a Former Colleague" MachinationsThroughTime

uneasyAlliance :: CardDef
uneasyAlliance =
  victory 1
    $ doubleSided
    $ addTrait Machination
    $ story "87035" "Uneasy Alliance" MachinationsThroughTime

unspeakableAbomination :: CardDef
unspeakableAbomination =
  victory 1
    $ doubleSided
    $ addTrait Plot
    $ story "87042" "Unspeakable Abomination" MachinationsThroughTime
