module Arkham.Campaigns.ChildrenOfBlood.Helpers where

import Arkham.ChaosToken
import Arkham.Classes.HasGame
import Arkham.Classes.Query
import Arkham.I18n
import Arkham.Id
import Arkham.Investigator.Types (Field (InvestigatorTaboo))
import Arkham.Matcher
import Arkham.Message.Lifted
import Arkham.Prelude
import Arkham.Projection
import Arkham.Source
import Arkham.Taboo

campaignI18n :: (HasI18n => a) -> a
campaignI18n a = withI18n $ scope "childrenOfBlood" a

codex :: (ReverseQueue m, Sourceable source) => InvestigatorId -> source -> Int -> m ()
codex iid (toSource -> source) n = scenarioSpecific "codex" (iid, source, n)

-- | A codex entry that acts on a particular enemy (Blood Money's party guests).
codexOn :: (ReverseQueue m, Sourceable source) => InvestigatorId -> source -> Int -> EnemyId -> m ()
codexOn iid (toSource -> source) n eid = scenarioSpecific "codexOn" (iid, source, n, eid)

{- | Seal a {blood} token on an investigator, honouring Children of Blood's
Additional Rules cap: "no more than a total of three {blood} tokens can be
sealed on a single investigator at any given time."
-}
sealBloodOn :: ReverseQueue m => InvestigatorId -> ChaosToken -> m ()
sealBloodOn iid token = do
  sealed <- select $ SealedOnInvestigator (InvestigatorWithId iid) #blood
  when (token `notElem` sealed && length sealed < 3) $ sealChaosToken iid iid token

{- | Whether the owner of a Children of Blood story asset is playing with a taboo
list at or past @tbl@. A story asset is set aside during setup and so never
passes through 'setTaboo' -- only decklist and campaign-deck cards do -- which
leaves its own 'assetTaboo' permanently 'Nothing'. The owner's list is the one
that counts (cf. Wither (4)).
-}
ownerTabooed :: HasGame m => TabooList -> Maybe InvestigatorId -> m Bool
ownerTabooed tbl = maybe (pure False) \iid -> maybe False (>= tbl) <$> field InvestigatorTaboo iid
