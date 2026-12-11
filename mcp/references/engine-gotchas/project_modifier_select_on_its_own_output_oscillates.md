---
title: project_modifier_select_on_its_own_output_oscillates
description: "a HasModifiersFor select whose matcher reads the value its own modifier changes is PRESENT ON EVERY OTHER PRELOAD — preloadModifiers reads the previous pass's map, so Snipe (1)'s ChaosTokenFaceIs select made its own [Zero] flip on and off, and the gather and the prompt one preload later can never agree"
---

`preloadModifiers` rebuilds `gameModifiers` from scratch after (nearly) every
message, and the pass reads modifiers through the **game it was handed**, i.e.
the map the *previous* pass produced:

```haskell
-- Modifier/Builder.hs:63-72, :99   getGame = the frozen g for the whole pass
-- GameEnv.hs:236                   getAllModifiers = gameModifiers <$> getGame
-- Game.hs:7698-7704                gameModifiers = <this pass's output>   (replaced, not merged)
```

So a `modifySelect*` whose **matcher** consults a value that the modifier it
emits **changes** is a two-cycle, not a fixed point. Snipe (1) was the live
instance:

```haskell
-- Event/Events/Snipe1.hs, before the fix
modifySelectMaybe attrs (mapOneOf ChaosTokenFaceIs [Skull, Cultist, Tablet, ElderThing, AutoFail]) \_ ->
  … pure [ChaosTokenFaceModifier [Zero]]
```

`ChaosTokenFaceIs` goes through `getModifiedChaosTokenFace` (`Game.hs:5971`,
`Helpers/ChaosToken.hs:46-53`), so:

| pass | map holds the modifier | face reads | matcher | emits |
| --- | --- | --- | --- | --- |
| n | no | `[Skull]` | True | yes |
| n+1 | yes | `[Zero]` | False — `Zero` is not one of the five | no |
| n+2 | no | `[Skull]` | True | yes |

**The gather and the prompt are always one pass apart, so they always
disagree.** `CheckWindows` and `Do (CheckWindows ws)` are in
`shouldPreloadModifiers`' False list (`Game.hs:7281-7282`), so ability gathering
(`Investigator/Runner.hs:2848` → `getActions` → `abilityRespondsToAny` →
`windowMatches`) runs on pass *k*. `runWindow` pushes `asWindowChoose …` =
`WindowAsk` (`Message.hs:3191-3193`), which is **not** excluded and therefore
preloads (pass *k+1*); only then does `Ask` publish the question. That is how an
ability lands in the question map whose own window matcher evaluates False in
the state the question is read in — Heavy Furs' `#cancel` `IsSymbol` reaction was
offered against a token that read `[Zero]` the moment the prompt existed. No
cache, no stale question, no empty-`ws` `AbilityLabel`
([[project_abilitylabel_without_windows_rejects_everything]]): two honest reads,
opposite phases.

The player-facing half is worse than the stray button: whether Snipe's own "0"
is in the map when the test resolves the token depends on the parity of
preloading messages since, so the card silently did nothing roughly half the
time. There was no `Snipe1Spec`.

Introduced by `99bdc374ea` (2024-12-05, "Update modifiers to get better
performance"), which mechanically rewrote a **printed**-face guard into a
modified-face matcher:

```haskell
-  getModifiersFor (ChaosTokenTarget t) (Snipe1Effect attrs)
-    | t.face `elem` [Skull, Cultist, Tablet, ElderThing, AutoFail] = maybeModified attrs do
+    modifySelectMaybe attrs (mapOneOf ChaosTokenFaceIs [Skull, …]) \_ -> do
```

**How to apply.** In a `HasModifiersFor`, select on something the emitted
modifier cannot touch. For a face substitution that is
`ChaosTokenOriginalFaceIs` / `IsOriginalSymbol` (the identity read — what
`t.face` used to be), as `TheHeartOfMadnessPart1.hs:54` and `Part2.hs:57`
already do, or a face-independent query like `ChaosTokenRevealedBy`
([[project_forcedchaostokenchange_token_target]]) — but note `ChaosTokenRevealedBy`
is **False at the `#cancel` window**: `RunDrawFromBag` stamps `revealedBy` only
on its local copy (`ChaosBag.hs:1041-1055`) and the bag's own copy is not
stamped until `RevealChaosToken` runs (:1100-1108). Everything else emitting a
face change was already safe — `ChaosTokenRevealedBy`
(`TheNecronomicon(Advanced)`, `EyeOfTheDeep`, `DeafeningBrass`,
`DeckOfPossibilities…`, `TheDrownedCity`), a raw `.face`/original-face read
(`Hastur` ×2, `ExoticAnimalCar`, `TheCultEnMasse…`, Heart of Madness), or a
`chaosTokenEffect`/`skillTestModifier` created from `RunMessage` on a fixed
token, which carries no condition at all.

Cards that read the modified face but emit a **value** modifier (`JimCulver`,
`Accursed`, `Skeptic1`, `PrimordialEvils`, `LabyrinthineChamber`, `DawnStar1`)
do not oscillate; they merely lag one preload behind a face substitution.

Probe for it from a spec by `tick`ing (`run Noop` forces a preload,
[[project_test_stale_modifiers_first_message]]) and reading the value twice: a
self-referential modifier alternates.

Related: [[project_test_stale_modifiers_first_message]],
[[project_modifier_cache_outlives_the_scenario]],
[[project_forcedchaostokenchange_token_target]].
