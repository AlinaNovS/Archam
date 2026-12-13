import * as JsonDecoder from 'ts.data.json';
import { Card, cardDecoder, } from '@/arkham/types/Card';

export type Search = {
  // A search is stored on the investigator whose zones were searched, which is not
  // always the one doing the searching: `searchInvestigator` is the searcher, and it
  // is what tells a client whether a given record is the search *it* is answering.
  searchInvestigator: string;
  searchFoundCards: Record<string, Card[]>;
}

export const searchDecoder = JsonDecoder.object<Search>({
  searchInvestigator: JsonDecoder.string(),
  searchFoundCards: JsonDecoder.record<Card[]>(JsonDecoder.array(cardDecoder, 'Card[]'), 'Dict<string, Card[]>'),
}, 'Search');

