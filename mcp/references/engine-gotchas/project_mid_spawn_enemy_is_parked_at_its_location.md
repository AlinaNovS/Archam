---
title: project_mid_spawn_enemy_is_parked_at_its_location
description: EnemySpawn's first pass parks the enemy AtLocation before the spawn resolves, so a modifier keyed on "at a location" flips mid-spawn and handleAloofChanges fires an engagement prompt whose answer the spawn then discards
---

`EnemySpawn` is two-phase (`Arkham/Enemy/Runner.hs:428`). The first pass resolves
where the spawn lands, defers the real spawn into a `Would` batch (`batched … do_
msg`), and **parks the enemy at that location in the meantime**:

```haskell
Just lid -> do
  batched \_ -> do ... ; do_ msg
  pure $ a' & placementL .~ AtLocation lid   -- provisional
```

For the whole span between that first pass and `Do (EnemySpawn …)` the enemy
looks like an ordinary in-play, unengaged enemy standing at a location — but its
placement is about to be overwritten by the spawn's own `PlaceEnemy`. The marker
for that span is `enemySpawnDetails` (set at `Runner.hs:454`, cleared on
`EnemySpawned` at `Runner.hs:664`); `After (EnemyEntered)` already keys off it
(`Runner.hs:770`, "Spawning enemies engage via the EnemySpawn flow … and are
skipped here").

**A modifier keyed on the enemy's location therefore changes value mid-spawn.**
`hereticModifiers`
(`Arkham/Scenarios/TheCircleUndone/TheWagesOfSin/Helpers.hs:69`) gives a Heretic
`AddKeyword Aloof` whenever it is **not** at a `Spectral` location, so across one
`EnemySpawn` message a Heretic goes Aloof (no location yet) → not-Aloof
(provisionally at a Spectral location). That is the `TODO` at `Helpers.hs:55`.

`handleAloofChanges` (`Arkham/Game.hs`) snapshots `select AloofEnemy` before
every message and afterwards runs `EnemyCheckEngagement` **inline** —
`runMessage`, not `push` — on every enemy that stopped being Aloof. With two
investigators at the location that reaches `chooseOne lead (targetLabels …
EnemyEngageInvestigator)` (`Runner.hs:1064`).

So in #6208 (The Wages of Sin, Unfinished Business 05178l flipping a Heretic back
into Joe's threat area) the lead player was asked "which investigator does the
Heretic engage: Carolyn / Joe", the answer ran `PlaceEnemy … (InThreatArea
Carolyn)`, and the still-queued `Do (EnemySpawn … SpawnPlaced (InThreatArea
Joe))` placed it in Joe's threat area over the top. Both answers produced the
same final state; the prompt was a lie, and it also fired a bogus
`EnemyWouldEngage`/`EnemyEngaged` window pair for whoever was picked. Fixed by
filtering `handleAloofChanges` to enemies with no spawn in flight.

**Two traps when diagnosing this class of bug.**

- `--trace` shows the `Ask` with **no producing message**, because
  `handleAloofChanges` (and `handleAsIfChanges`, `handleDefeatedByModifiers`, …)
  dispatch with a bare `runMessage` that the observer never sees. An `Ask` whose
  immediately preceding trace line cannot plausibly have produced it means one of
  the post-message `handle*Changes` hooks in `Arkham/Game.hs`.
- `arkham-replay --undo 1` could not re-raise the prompt (see
  [[project_replay_undo_cannot_reraise_a_will_handler_prompt]]) — the saved queue
  for a step is post-question. The prompt was found in step 2252's
  `choicePatchDown`, which re-adds the whole `gameQuestion`, and reproduced by
  undoing to the step *before* it (`--undo 3`) and replaying the answers forward.
