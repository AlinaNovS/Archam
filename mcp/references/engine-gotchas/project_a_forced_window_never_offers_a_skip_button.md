---
title: project_a_forced_window_never_offers_a_skip_button
description: "A window holding a forced ability never emits SkipTriggersButton, so `isPerishableObjective` (Entity/Answer.hs, Game.vue) is never asked about a ForcedAbility Objective — widening it to admit one is dead code"
---

`isPerishableObjective` exists in two mirrored copies and both read
`Objective inner -> isReaction inner`, where `isReaction` admits only
`ReactionAbility` / `ConstantReaction` / `CustomizationReaction`:

- `backend/arkham-api/library/Entity/Answer.hs:633-645` — gates the `SkippedObjective`
  log line, from `skippedObjective` (`:626-628`)
- `frontend/src/arkham/views/Game.vue:1246-1255` — gates the Skip All confirmation,
  via `isReactionType` and `skipDiscardsLastObjective`

`Objective (ForcedAbility …)` is absent from both. That looks like a hole, and it is
the obvious candidate when an act's `AllUndefeatedInvestigatorsResigned` Objective
goes missing — all 39 acts/agendas carrying that criterion publish exactly that shape,
and losing one ends the scenario with no resolution. **It is not a hole.** Neither
predicate can ever be handed a forced ability.

`isForcedAbilityType` (`Helpers/Ability.hs:818-823`) unwraps the wrappers —
`Objective aType -> isForcedAbilityType … aType`, `DelayedAbility aType -> …`,
`ForcedAbility {} -> True` — so an act's `Objective (ForcedAbility …)` **is** forced.
Both window builders branch on that before any skip button is emitted:

- **`runWindow`** (`Investigator/Runner.hs:556`): `anyForced <- anyM (isForcedAbility iid) actions`.
  The forced branch materialises initiations through `ResolveWindowInitiations` and emits
  no skip at all — the comment at `:592-594` is explicit, *"it is worked through until
  empty with no skip button, which would make them mandatory."* Only the `else` branch
  appends `[SkipTriggersButton iid | skippable]` (`:659`).
- **`handlePlayerWindowV2`** (`Investigator/Runner/Action.hs:608-610`):
  `anyForced <- …; unless anyForced $ do …`, and only that guarded body appends
  `[SkipTriggersButton investigatorId]` (`:646`).

Those are the only two production sites that emit `SkipTriggersButton`. The
`additionalActions` list that `handlePlayerWindowV2` appends *outside* the guard is not
a way in: **every** `PlayerWindow` push in the tree passes `[]` (`Game.hs:7253`,
`Message/Lifted.hs:2679`), and a non-empty value only ever comes from
`handlePlayerWindow` re-pushing what it was already handed.

And both consumers are reachable only through a skip button: the backend matches
`SkipTriggersButton iid | any offersObjective qs`, where `qs` is that window's own
choice list; the frontend's `skipTriggerEntries` (`Game.vue:1322-1343`) yields a seat
only when its choices contain `SKIP_TRIGGERS_BUTTON`, and `continueSkipAll` (`:1758`)
draws exclusively from `authorizedSkipTriggerEntries`.

So a forced Objective is unskippable **by construction**, not by that predicate. The
tell in an export is the window itself: a `WindowChooseOne` holding one `AbilityLabel`
and zero `SkipTriggersButton`.

**How to apply:** `isReaction` there is standing in for "does not recur" — the
exclusion it was written for is the clue-spend `Objective (FastAbility cost)` that
every act with an `advanceCost` republishes in every player window, which loses nothing
when skipped. That reading is right, and a `ForcedAbility` Objective genuinely does not
recur, so the name misleads. Do not fix it by widening the predicate anyway: the branch
cannot be taken, and adding it advertises a hazard the engine forecloses, so the next
reader infers that forced objectives *are* skippable. If a forced Objective really does
go missing, the cause is upstream of the skip machinery.

Checked for #6162 (A Light in the Fog, act 07238 *Worshippers of the Deep*), where two
investigations independently reached this predicate and a third confirmed it before
anyone checked reachability. Related: [[project_act_advance_side_dispatch]],
[[project_skip_all_triggers]], [[project_must_advance_objective_forced]],
[[project_replay_cached_question_needs_undo]].
