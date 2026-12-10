# Revealed chaos tokens with no prompt behind them are INVISIBLE

`requestChaosTokens` (`Message/Lifted.hs:3529`) pushes `RequestChaosTokens` and
then its own `ResetChaosTokens`, so a `RequestedChaosTokens` handler that raises
**no** question leaves `FocusChaosTokens` and `UnfocusChaosTokens` inside the
*same* engine step. The client is only ever sent the end state of a step, so the
reveal is completely invisible — the card reads as having done nothing and gone
straight to discard, with no error and no log line.

Final Rhapsody (`02013`) gated its only prompt behind `when (damageCount > 0)`,
so a draw with no [skull]/[auto_fail] showed the player nothing at all, which is
exactly what report #6200 described ("it just discard and have not activiated to
reveal 5 tokens"). Unknowable Past (Return to Shattered Aeons) had the same
shape over 4 tokens. The idiom is an **unconditional** `continue_` / `continue`
(`Message/Lifted/Prompt.hs:129-133`) — Dark Future, Twist of Fate, Painful
Reflection and Compulsion all call it, and it is the one thing holding the
focused tokens on screen. Note `continue_` pushes a one-option `chooseOne`, not
`chooseOrRunOne`, so it does not auto-run; keep it ahead of `resetChaosTokens`
in the handler or the unfocus beats the prompt.

The replay tell is `jq '[.gameFocusedChaosTokens[].chaosTokenFace]'` on the
output: `[]` at the next stop means the player saw nothing. For #6200 that went
`[]` → `["Zero","PlusOne","MinusOne","MinusTwo","MinusThree"]`, with the pending
question going from another seat's hand-size discard to
`ChooseOne ["$label.continue"]` on the drawing investigator's own player.

Second trap in the same handler: count **modified** faces, not `chaosTokenFace`.
Parallel Jim Culver (`90049`) resolves a revealed [elder_sign] as a [skull] via
`chaosTokenEffect … (ChaosTokenFaceModifier [Skull])`, and his
`Will (RevealChaosToken …)` handler fires on **every** reveal, not just skill
tests — so a raw-face read silently ignores the swap on the card that is his own
signature weakness. Use `traverse getModifiedChaosTokenFace` plus
`count (any …)`, never the flattening `getModifiedChaosTokenFaces`, which
concatenates and double-counts a token mapped to several faces.

To force a specific reveal in `arkham-replay`, inject
`{"tag":"Raw","contents":{"tag":"ChaosBagMessage","contents":{"tag":"DebugSetForcedChaosTokenDraws_","contents":["Zero","PlusOne",…]}}}`
as the first `--answers` entry (`ChaosBag.hs:750` sets `forceDrawL`). It bumps
`questionVersion`, so the following `Answer` must use the incremented value or
it is dropped as `answer N unhandled: Stale question`. And see
[[project_stack_exec_runs_the_installed_binary]] — `stack exec arkham-replay`
served 90-minute-old code through this whole verification until the run was
pointed at
`arkham-api/.stack-work/dist/<arch>/<ghc>/build/arkham-replay/arkham-replay`
directly; the stale binary reproduced the *pre-fix* behaviour perfectly and
looked like the fix not working.
