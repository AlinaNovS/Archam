module Arkham.Investigator.Cards.AmandaSharpe (amandaSharpe) where

import Arkham.Ability
import Arkham.Card
import Arkham.GameEnv (getCardMaybe)
import Arkham.Helpers.Modifiers (ModifierType (..))
import Arkham.Helpers.SkillTest
import Arkham.Investigator.Cards qualified as Cards
import Arkham.Investigator.Import.Lifted
import Arkham.Investigator.Types (Field (..))
import Arkham.Matcher hiding (PlaceUnderneath)
import Arkham.Message.Lifted.Choose
import Arkham.Projection
import Arkham.Skill.Cards qualified as Skills

newtype AmandaSharpe = AmandaSharpe InvestigatorAttrs
  deriving anyclass (IsInvestigator, HasModifiersFor)
  deriving newtype (Show, Eq, ToJSON, FromJSON, Entity)
  deriving stock Data

amandaSharpe :: InvestigatorCard AmandaSharpe
amandaSharpe =
  investigator AmandaSharpe Cards.amandaSharpe
    $ Stats {health = 7, sanity = 7, willpower = 2, intellect = 2, combat = 2, agility = 2}

instance HasAbilities AmandaSharpe where
  getAbilities (AmandaSharpe attrs) =
    [ self_ attrs 1 $ forced $ PhaseBegins #when #investigation
    , self_ attrs 2 $ forced $ InitiatedSkillTest #at You #any #any #any
    ]

instance HasChaosTokenValue AmandaSharpe where
  getChaosTokenValue iid ElderSign (AmandaSharpe attrs) | iid == toId attrs = do
    pure $ ChaosTokenValue ElderSign (PositiveModifier 0)
  getChaosTokenValue _ token _ = pure $ ChaosTokenValue token mempty

instance RunMessage AmandaSharpe where
  runMessage msg i@(AmandaSharpe attrs) = runQueueT $ case msg of
    SetupInvestigator iid | iid == attrs.id -> do
      attrs' <- liftRunMessage msg attrs
      pure . AmandaSharpe $ attrs' & setMeta @(Maybe CardId) Nothing
    UseThisAbility iid (isSource attrs -> True) 1 -> do
      drawCards attrs.id attrs 1
      let mCard =
            preview _PlayerCard
              =<< (\cardId -> find ((== cardId) . toCardId) (investigatorCardsUnderneath attrs))
              =<< toResult attrs.meta
      for_ mCard \card -> do
        obtainCard card
        push $ AddToDiscard iid card
      doStep 1 msg
      pure $ AmandaSharpe $ attrs & setMeta @(Maybe CardId) Nothing
    DoStep 1 (UseThisAbility iid (isSource attrs -> True) 1) -> do
      playerCards <-
        fieldMap InvestigatorHand (filter (isJust . preview _PlayerCard)) iid
      case find (`cardMatch` cardIs Skills.whispersFromTheDeep) playerCards of
        Nothing -> do
          let hand = filter (`cardMatch` NonWeakness) playerCards
          when (notNull hand) do
            chooseOrRunOneM iid $ targets hand $ handleTarget iid (attrs.ability 1)
        Just whispersFromTheDeep -> do
          chooseOneM iid do
            abilityLabeled iid (mkAbility (proxied whispersFromTheDeep.id attrs) 1 (forced AnyWindow)) do
              handleTarget iid (attrs.ability 1) whispersFromTheDeep.id
      pure i
    HandleTargetChoice iid (isAbilitySource attrs 1 -> True) (CardIdTarget cid) -> do
      -- The hand record first, not the registry's: a card id that outlived a ResetGame has
      -- no registry entry and `getCard` on it is a hard error that locks the game (#6129).
      -- 'PlaceUnderneath' also strips the hand by whole-record equality, so a drifted
      -- registry copy would leave the card in hand as well as underneath.
      -- Obscure Studies routes its own card through here while it is in play rather than in
      -- hand, so fall back to the registry -- `getCardMaybe`, which cannot error (#6149).
      hand <- field InvestigatorHand iid
      mCard <- case find ((== cid) . toCardId) hand of
        Just card -> pure (Just card)
        Nothing -> getCardMaybe cid
      case mCard of
        Nothing -> pure i
        Just card -> do
          placeUnderneath iid (only card)
          pure $ AmandaSharpe $ attrs & setMeta @(Maybe CardId) (Just cid)
    UseThisAbility iid (isSource attrs -> True) 2 -> do
      let meta = toResult @(Maybe CardId) attrs.meta
      withSkillTest \sid -> do
        for_ meta \cardId -> do
          -- because we force it to be committed, we do not pay additional costs.
          -- These must land before the committability check, which folds the
          -- card's own additional cost into its affordability guard.
          skillTestModifiers sid attrs cardId [MustBeCommitted, NoAdditionalCosts, LeaveCardWhereItIs]
          skillTestModifiers sid attrs iid [AsIfInHandFor NotForPlay cardId]
          doStep 1 msg
      pure i
    DoStep 1 (UseThisAbility iid (isSource attrs -> True) 2) -> do
      for_ (toResult @(Maybe CardId) attrs.meta) \cardId -> do
        -- Ability 1 put it there, so read it back from underneath rather than the registry,
        -- which a ResetGame survivor is missing from entirely (#6129).
        for_ (find ((== cardId) . toCardId) (investigatorCardsUnderneath attrs)) \card ->
          whenM (getIsCommittable iid card) $ commitCard iid card
      pure i
    ElderSignEffect iid | attrs `is` iid -> do
      withSkillTest \sid -> do
        for_ (toResult @(Maybe CardId) attrs.meta) \cardId -> do
          chooseOneM iid do
            labeledI "doubleSkillIcons" $ skillTestModifier sid (toSource attrs) cardId DoubleSkillIcons
            labeledI "doNotDoubleSkillIcons" nothing
      pure i
    _ -> AmandaSharpe <$> liftRunMessage msg attrs
