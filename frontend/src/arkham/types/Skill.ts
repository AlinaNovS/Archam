import * as JsonDecoder from 'ts.data.json';
import { v2Optional } from '@/arkham/parser';
import { TabooList, tabooListDecoder } from '@/arkham/types/TabooList';
import { Customization, customizationsDecoder } from '@/arkham/types/Customization';
import { ChaosToken, chaosTokenDecoder } from '@/arkham/types/ChaosToken';

export type Skill = {
  id: string;
  cardId: string;
  cardCode: string;
  customizations: Customization[];
  sealedChaosTokens: ChaosToken[];
  mutated?: string;
  /* The taboo list this copy is played under; decides whether the card def's
   * `taboo` entry applies to it. */
  taboo?: TabooList;
}

export const skillDecoder = JsonDecoder.object<Skill>({
  id: JsonDecoder.string(),
  cardId: JsonDecoder.string(),
  cardCode: JsonDecoder.string(),
  customizations: customizationsDecoder,
  sealedChaosTokens: JsonDecoder.array<ChaosToken>(chaosTokenDecoder, 'ChaosToken[]'),
  mutated: v2Optional(JsonDecoder.string()),
  taboo: v2Optional(tabooListDecoder),
}, 'Skill');
