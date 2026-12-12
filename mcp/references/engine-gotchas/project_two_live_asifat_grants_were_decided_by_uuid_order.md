---
title: project_two_live_asifat_grants_were_decided_by_uuid_order
description: "Two simultaneous AsIfAt modifiers were resolved with headMay over a list ordered by random EffectId, so a nested ability resolved at the OUTER grant's location"
---

`AsIfAt LocationId` is a **singular** state — "treat yourself as being at L" — but it is
stored in the ordinary unordered modifier list, and all three readers took the first one
they found:

- `Game.hs` `InvestigatorLocation` field (`headMay $ mods & mapMaybe …`)
- `getAsIfLocationMap`
- `handleAsIfChanges`

Effect-sourced modifiers reach `gameModifiers` in **`EffectId` order** — `preloadModifiers`
walks `gameEntities`, whose `entitiesEffects` is a `Map EffectId Effect`, so the keys are
random UUIDs from the game's seeded RNG. With two grants live, which one governed was an
arbitrary comparison of two UUIDs, with no reference to which ability was resolving.

**Two are live whenever an ability that grants `AsIfAt` resolves INSIDE another that does.**
Two copies of **Spiritual Echo (2)** (`11075`) attached to different locations do exactly
this: the outer echo's copied `UseAbility` opens a fresh `After ActivateAbility` window, the
other copy is legitimately offered there (only the SAME copy is blocked, by the
`CannotTriggerAbilityMatching (AbilityIs (toSource attrs) 1)` from
[[project_reaction_copy_return_ordering]]), and `temporaryModifiers` brackets each grant
across the whole resolution — `[CreateEffect, <body>, DisableEffect]` — so the outer effect
is still alive while the inner one runs. Under `TabooList25` both copies also stay attached
until end of turn, which is what makes the double-stack reachable at all.

In #6227 the inner echo investigated the OUTER echo's location — a room with no clues left —
instead of the investigator's own location, which still had one. Three Sixth Sense skill
tests in the export, two of them pointed at the same location.

**Fixed** with `resolveAsIfAt :: [Source] -> [Modifier] -> Maybe LocationId` (`Game.hs`,
beside `getAsIfLocationMap`), which all three readers call: among the live grants, prefer the
one whose `modifierSource` sits nearest the top of **`gameActiveAbilities`**, the stack the
runner already maintains innermost-first (`Game/Runner.hs` `UseAbility _ a _ -> activeAbilitiesL %~ (a :)`,
popped by `ResolvedAbility`). The echo's modifier source is `attrs.ability 1`, which is
exactly `toSource` of its stack entry, so the match is direct. A grant whose source is not an
active ability sorts last (`maxBound`), `List.sortOn` is stable, and `[]`/`[x]` short-circuit,
so a single live grant is byte-identical to the old behaviour — only the previously-undefined
case changes. `InvestigatorLocation` switched `getModifiers` → `getFullModifiers` to keep the
source; they differ only by `map modifierType`.

This also makes **Sixth Sense**'s own "investigate that connecting location **instead**"
relocation beat a Spiritual Echo grant, which its text requires: the asset's ability sits
above the echo on the stack.

**Replay tell / verification.** The bug is NOT flaky run-to-run — the ids come from the
save's seeded RNG, so a given game reproduces the same wrong answer; it is arbitrary only
with respect to nesting order. `--undo 1` landed exactly on the `WindowChooseOne` offering the
second copy, with `gameActiveAbilities` holding the first and one live `AsIfAt`. The
observable is the Sixth Sense card effect's `InvestigationTarget` for the new skill test:

```bash
jq -c '[.gameEntities.effects | to_entries[] | select(.value.cardCode=="c05322")
        | {st: .value.skillTest, target: .value.target.contents}]' after.json
```

Note `gameModifiers` in the export is a **list of `[target, [modifier]]` pairs**, not an
object — `jq` paths keyed by target name come back null.

Relates to [[project_reaction_copy_return_ordering]].
