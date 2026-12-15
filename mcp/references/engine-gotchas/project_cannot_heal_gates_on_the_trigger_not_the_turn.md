---
title: project_cannot_heal_gates_on_the_trigger_not_the_turn
description: "A 'cannot heal' restriction gates on who TRIGGERS the healing ability. The active investigator is not that investigator outside a criteria or playability pass, so HealableAsset's active-investigator read blocked a bystander's reaction during Marie's turn and let Marie's own reaction through during someone else's"
---

Arkham Grimoire v1.2 (FAQ, p42) on Called to Guinée, with "triggers" newly emphasised:

> While Called to Guinée is in Marie's threat area, no ability or effect she **triggers**
> can heal damage from any card. However, this does not prevent another investigator, or a
> scenario effect, from healing her or a card she controls.

So `CannotHealDamage` is keyed on the source's controller — **not** whose turn it is, and
**not** who controls the card being healed. The same reading applies to the other two
performer restrictions in the engine, both of which print the same "while you … you cannot
heal" shape: `CannotHealHorror` (Foul Swamp 81016) and `CannotHealHorrorOnOtherCards`
(Rational Thought 05008). Their target-side counterparts are
`CannotHaveDamageHealed`/`CannotHaveHorrorHealed`; do not confuse the two.

## The active investigator is not the performer

Only two passes re-scope `gameActiveInvestigatorId` to the investigator being asked about:

- `getCanPerformAbility` (`Helpers/Ability.hs`) wraps **only** `passesCriteria` in
  `withActiveInvestigator iid`.
- `getIsPlayableWithResources'` (`Helpers/Playable.hs`) wraps the whole check in
  `asActive iid`.

Everything else runs with whichever seat the engine last made active — the turn player
during a turn, the lead investigator during the Mythos phase. In particular:

- **Window matching.** `getCanPerformAbility`'s `windowMatches` call is outside the
  wrapper, and so is `runWindow`'s (`Investigator/Runner.hs`). `Do (CheckWindows ws)` is
  dispatched to every seat's own `RunMessage`; none of them re-points the active
  investigator, and neither does `WindowAsk`/`Ask`/`UseAbility`.
- **An ability's own body.** `UseThisAbility iid …` carries the performer as an argument;
  nothing sets it active.

A matcher that reads `getActiveInvestigatorModifiers` for a *performer* restriction
therefore answers about the wrong investigator in both of those, and answers correctly in
the criteria pass — so an ability is offered and then finds no targets, or is never
offered at all.

## What was wrong

`HealableAsset`'s damage branch (`Game.hs`) read `getActiveInvestigatorModifiers` and
ignored its `Source` entirely (`HealableAsset _source …`). The asset runner has **no**
cannot-heal guard of any kind (`Asset/Runner.hs`'s `HealDamage`/`HealHorror` just remove
tokens), unlike the investigator side where `sourcePerformerHasModifier` re-checks at every
heal step in `Investigator/Runner/Damage.hs` — so this matcher was the only gate, in both
directions:

- **Wrongly blocked.** Marie has Called to Guinée; it is her turn. Another investigator at
  her location holds Bandages (08073/12073, `[reaction]` after an investigator or Ally at
  your location takes damage). An Ally there is dealt damage. `HealableAsset` runs inside
  Bandages' *window matcher* with Marie active, returns `[]`, the window does not match —
  the bystander's reaction is never offered. Marie triggered nothing.
- **Wrongly allowed.** Same two cards, other investigator's turn, Bandages controlled by
  **Marie**. The gate reads the turn player's modifiers, the ability is offered, and
  Marie's own reaction heals the Ally. That is the case the ruling's "triggers" forbids.

Also reachable from the resolution side: any `select $ HealableAsset …` in an ability body
that can fire outside the performer's turn (Bandages, Medical Student, Jessica Hyde (1)).
Action abilities (First Aid (3), Surgical Kit (3) ability 2, Kerosene (1)) are safe by
accident — the performer is the turn player.

## The gate

`sourcePerformerCannotHealDamage` (`Game.hs`, next to `getActiveInvestigatorModifiers`) is
now the single definition, used by both `HealableInvestigator` and `HealableAsset`:
`getSourceController source` is the performer for every player-card ability source
(`AbilitySource` unwraps to the card's controller, `UseAbilitySource` to the user). A
source with no controller — `GameSource`, a location or encounter ability — is a scenario
effect and is **not** restricted, which the ruling says explicitly.

The one fallback: a playability check rewrites `ThisCard` to `CardCostSource`, which has
no controller, but that pass already runs under `asActive iid`, so the active investigator
*is* the would-be performer there. Without it, a card whose criteria name their own source
(Infuse Life) stays playable with no legal target. See
[[project_cardcostsource_playability_performer]].

## Still on the active investigator (known, unfixed)

The **horror** gates were deliberately left alone, so that `HealableAsset` and
`HealableInvestigator` agree with each other:

- `HealableAsset`'s `HorrorType` branch (`Game.hs`).
- `HealableInvestigator`'s `HorrorType` pre-filter in `getInvestigatorsMatching`
  (`Game.hs`), which uses `active` twice — once for the modifier read and once for
  `InvestigatorWithId active <> matcher`.

Both have the identical trap. The Rational Thought shape is the uglier one: during Carolyn
Fern's turn another seat's horror heal is narrowed to `CannotHealHorrorOnOtherCards`'s
target, and since that target is a *treachery*, the asset branch's
`AssetTarget aid -> …; _ -> pure []` answers `[]` — every other investigator's horror heal
silently finds nothing. Fixing it is a wider change (every horror heal in the game, two
hot matcher paths, Foul Swamp and Rational Thought) and wants its own verification.

## Red herrings

`YourLocation`/`You` inside a window matcher resolve against the active investigator too,
by the same mechanism (see [[project_onlyskillTestsource_never_replaced_you]]). That is a
separate, broader problem and it masks this one whenever the two seats are colocated, which
for Bandages they always are.
