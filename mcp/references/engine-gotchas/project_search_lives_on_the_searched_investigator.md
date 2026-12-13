# A search lives on the SEARCHED investigator, so the searcher may be someone else

`Arkham/Investigator/Runner.hs` stores a `Search` under the guard `iid' == toId a`,
where `iid'` is the search's **target** — the investigator whose zones are being
looked through. `searchInvestigator` inside that record is the one doing the
searching. For almost every card in the tree the two are the same investigator,
because the idiom for touching someone else's deck is to make *them* the searcher
too (`search iid' source iid'` — Old Book of Lore, No Stone Unturned, Tetsuo Mori,
Leo Anderson). Nothing enforces that, and two places used to assume it:

- **`DrawFocusedToHand InvestigatorId Target Zone CardId`** was dispatched on its
  **Target** (the recipient). `handleDrawFocusedToHand`'s `findFocusedCard` only
  looks in `a`'s own found cards and own deck/hand/discard, so when the recipient
  is not the search's owner the card is nowhere to be found and the handler falls
  through to `pure a` — a **silent no-op**, no error, no log line.
- **The client** read `investigator.foundCards` off *the viewing player's own*
  investigator (`Question.vue`, `ChoiceModal.vue`, `revealedCards`). With the
  search on someone else, the prompt renders **zero cards** while offering three
  `CardIdTarget` choices: an unanswerable question, and the game is stuck with no
  way forward but undo.

Both bit **Skills of Another Life** (`:ages-unwound:248`, "Search the top three
cards of another investigator's deck ... and draw it"), the first card where the
searcher and the deck's owner genuinely differ. Patrice searched Minh's deck and
the game blocked (#6221).

Fixed by making the owner the routing key: `handleResolveSearch` now builds
`DrawFocusedToHand a.id ...` (`a` is always the search's owner there) instead of
`iid` (the searcher), the dispatch matches on that first field, and the client
asks `searchFoundCardsFor` for the search whose `searchedBy` is *it*. A
self-search takes the identical path, since its record names its own owner as the
searcher.

## Watch for

- **This is reachable from the card builder.** `Arkham/Custom/Steps.hs`'s search
  step takes `"of": <investigator>` alongside `"found": "draw"`/`"drawUpTo"`/
  `"drawAll"`, so a custom card can be authored into exactly this shape.
- `AddFocusedToHand` still conflates owner and recipient the old way
  (`Arkham/Scenario/Runner.hs`, `Arkham/Investigator/Runner/Search.hs`). No card
  reaches it cross-deck today — Ages Unwound's true-solo `searchDummyDeck` points
  it at a *scenario* deck, which the Scenario runner handles on its own path — so
  it was left alone. Fix it the same way if a card ever needs it.
- `handleDrawToHandFrom` records the draw under `searchL` on the **recipient**, so
  for a cross-deck draw the search's `drawnCards` stays empty and
  `handleSearchEnded`'s after-draw window does not see it. The ordinary draw
  windows still fire, from `drawToHandFrom`'s own frame.
- `--undo` cannot re-raise one of these prompts (the queue snapshot is past it).
  Re-fire the revelation with a `Raw` answer instead — see
  [[project_arkham_replay_reserves_pre_gathered_abilities]].

The campaign's sibling card **Army of One** sidesteps all of this by not using the
`search` machinery at all: it reads the top 6 by hand and uses `focusCards` (a
global, so every client renders it) + `chooseNM` + `drawCardFrom iid
(Deck.InvestigatorDeck other)`. That still works, and is the fallback if a card
needs a cross-deck draw without being a "search" — but it fires no
searched-a-deck windows.
