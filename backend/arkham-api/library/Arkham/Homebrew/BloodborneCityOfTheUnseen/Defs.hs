{-# LANGUAGE TemplateHaskell #-}

module Arkham.Homebrew.BloodborneCityOfTheUnseen.Defs (module Arkham.Homebrew.BloodborneCityOfTheUnseen.Defs) where

import Arkham.Homebrew.BloodborneCityOfTheUnseen.CardDefEntries ()
import Arkham.Homebrew.DefsBase
import Arkham.Homebrew.Generate (generateHomebrewCardDefs)

data BloodborneCityOfTheUnseenDefs

{- | Card definitions are discovered: every @<name> :: CardDef@ under
@CardDefs/@ is registered, and sorted by its card type (see 'discoveredDefs').
No campaign-specific traits or actions are needed yet for this pilot slice,
so 'hdTraits'/'hdActions'/'hdActionAffordability' are left at their
'discoveredDefs' defaults (empty). Missing this file (not just CardDefEntries.hs)
was the real root cause of "missing card def for location" at runtime --
2026-10-08, found live.
-}
-- TEMPORARILY DISABLED 2026-12-15: linking this campaign's discovered
-- instances (IsHomebrewDefs/IsHomebrewTokens/IsHomebrewContent) hits a
-- reproducible "undefined reference to ...closure" at final link time,
-- the same unresolved bug class documented in project memory from
-- 2026-10-15 (7 rebuild attempts, never root-caused). Commenting out the
-- instance here (and in Tokens.hs/Content.hs) unplugs this campaign from
-- the engine's TH discovery without touching any of its game logic, so
-- the rest of the backend builds. Re-enable once the link bug is solved.
-- instance IsHomebrewDefs BloodborneCityOfTheUnseenDefs where
--   homebrewDefs = discoveredDefs $(generateHomebrewCardDefs)
