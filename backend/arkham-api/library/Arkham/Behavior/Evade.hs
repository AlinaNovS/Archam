module Arkham.Behavior.Evade where

import Arkham.Action qualified as Action
import Arkham.Calculation
import Arkham.Classes.HasGame (HasGame)
import Arkham.Classes.HasQueue (HasQueue)
import Arkham.GameEnv (getWindowTick)
import Arkham.Helpers.Message (push)
import Arkham.Helpers.SkillTest qualified as Msg
import Arkham.Helpers.SkillTest.Lifted (evade)
import Arkham.Helpers.Window (checkAfter, checkWhen, checkWindows, checkWindowsAt, wouldWindows)
import Arkham.Id
import Arkham.Message (Message (Do, Would), pattern EnemyEvaded, pattern EvadeEnemy)
import Arkham.Message.Lifted.Queue (ReverseQueue)
import Arkham.Prelude
import Arkham.SkillTestResult (SkillTestResult (SucceededBy))
import Arkham.SkillType
import Arkham.Source
import Arkham.Target
import Arkham.Window (mkAfter, mkWhen)
import Arkham.Window qualified as Window

{- | The 'Evadable' behavior. Used by 'Arkham.Enemy.Runner' (real enemies) and
'Arkham.EnemyLocation.Runner' (enemy-locations) and anything else that should
be evadable.
-}

{- | Push an 'EvadeEnemy' for an entity in response to the player using its
'AbilityEvade' UI ability. The entity is identified by an 'EnemyId' for
routing through the evade subsystem (enemy-locations pass a coerced id).
-}
pushEvadeAbility
  :: (HasQueue Message m, MonadRandom m, Sourceable s)
  => EnemyId
  -> InvestigatorId
  -> s
  -- ^ the ability source
  -> m ()
pushEvadeAbility eid iid src = do
  sid <- getRandom
  push $ EvadeEnemy sid iid eid (toSource src) Nothing SkillAgility False

{- | Resolve a 'TryEvadeEnemy' message: set up the standard evade skill test
using the entity's stored evade value as the default difficulty.
-}
resolveTryEvade
  :: (ReverseQueue m, Targetable a)
  => a
  -- ^ the entity (used as the resolution target if @mTarget@ is unset)
  -> Maybe GameCalculation
  -- ^ the entity's evade value, if any; @Nothing@ falls back to 'Fixed 0'
  -> SkillTestId
  -> InvestigatorId
  -> Source
  -> Maybe Target
  -> SkillType
  -> m ()
resolveTryEvade entity defaultDifficulty sid iid source mTarget skillType = do
  let entityTarget = toTarget entity
  let target = maybe entityTarget (ProxyTarget entityTarget) mTarget
  let difficulty = fromMaybe (Fixed 0) defaultDifficulty
  evade sid iid source target skillType difficulty

{- | Build the standalone evade-skill-test 'Message' for an entity (without
pushing it).
-}
mkEvadeMessage
  :: Targetable a
  => a
  -> GameCalculation
  -> SkillTestId
  -> InvestigatorId
  -> Source
  -> Maybe Target
  -> SkillType
  -> Message
mkEvadeMessage entity difficulty sid iid source mTarget skillType =
  let entityTarget = toTarget entity
      target = maybe entityTarget (ProxyTarget entityTarget) mTarget
   in Msg.evade sid iid source target skillType difficulty

{- | Resolve a successful evasion. The @SuccessfulEvadeEnemy@ windows are NOT
built here: they ride on the @EnemyEvaded@ funnel
('successfulEvadeWindows'/'pushEvadedWindows') so that an evasion resolved by a
card instead of by the enemy gets them too.

Only a NON-proxied evade reaches this at all. When a card proxies the evade
(@setTarget@ on the ChooseEvade, giving
@ProxyTarget (EnemyTarget eid) (AssetTarget aid)@), the runner's
@Successful (Action.Evade, …)@ handler is addressed to the card, not the enemy,
and the card pushes its own @EnemyEvaded@. #6166
-}
pushSuccessfulEvade
  :: HasQueue Message m
  => InvestigatorId -> Source -> EnemyId -> Int -> m ()
pushSuccessfulEvade iid _source eid _n = push $ EnemyEvaded iid eid

{- | The when/after @SuccessfulEvadeEnemy@ windows for an evasion that came out
of a successful evade skill test, or @([], [])@ for an automatic one (which has
no such test, and so got no windows before this either).

Read off the live skill test rather than carried on the message: that is what
lets a PROXIED evasion -- Stealth, Handcuffs, Bait and Switch (3), Shroud of
Shadows, Unspeakable Oath: Cowardice -- fire them, since none of those ever
reaches 'pushSuccessfulEvade'. @st.target.enemy@ unwraps the @ProxyTarget@
itself. #6166
-}
successfulEvadeWindows
  :: HasGame m
  => InvestigatorId -> EnemyId -> m ([Message], [Message])
successfulEvadeWindows iid eid = runDefaultMaybeT ([], []) do
  st <- MaybeT Msg.getSkillTest
  guard $ st.action == Just Action.Evade
  guard $ st.investigator == iid
  guard $ st.target.enemy == Just eid
  SucceededBy _ n <- MaybeT Msg.getSkillTestResultWithResultModifiers
  whenMsg <- lift $ checkWhen $ Window.SuccessfulEvadeEnemy iid st.source eid n
  afterMsg <- lift $ checkAfter $ Window.SuccessfulEvadeEnemy iid st.source eid n
  pure ([whenMsg], [afterMsg])

{- | Push the mechanical half of an evasion (@Do msg@) wrapped in the standard
cascade: the @EnemyWouldBeEvaded@ would-batch fronting the when/after
@EnemyEvaded@ windows. Cancelling the batch drops the @Do msg@ along with both
windows, so a reaction that replaces the evasion (Reminiscence (Covenant))
leaves the enemy engaged and ready.

The @SuccessfulEvadeEnemy@ windows ride here too, INSIDE the batch, so
cancelling a replaced evasion suppresses them as well -- you did not evade. The
@after@ one still sits behind @Do msg@, so reactions keep seeing the enemy
already exhausted and disengaged (Right Under Their Noses vs Terror of the
Stars).
-}
pushEvadedWindows
  :: (HasGame m, HasQueue Message m, MonadRandom m)
  => InvestigatorId -> EnemyId -> Message -> m ()
pushEvadedWindows iid eid msg = do
  (batchId, wouldMsgs) <- wouldWindows $ Window.EnemyWouldBeEvaded iid eid
  conditionTick <- getWindowTick
  whenWindow <- checkWindows [mkWhen $ Window.EnemyEvaded iid eid]
  afterWindow <- checkWindowsAt conditionTick [mkAfter $ Window.EnemyEvaded iid eid]
  (successWhen, successAfter) <- successfulEvadeWindows iid eid
  push
    $ Would batchId
    $ wouldMsgs
    <> successWhen
    <> [whenWindow, Do msg, afterWindow]
    <> successAfter
