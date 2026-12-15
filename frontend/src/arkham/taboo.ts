import { TabooList } from '@/arkham/types/TabooList'

/* Newest first: picking a taboo list almost always means picking the current
 * one, and the engine only ever compares with >=, so order is presentation. */
export const allTabooLists: TabooList[] = [
  "TabooListGrimoire12",
  "TabooList25",
  "TabooList24",
  "TabooList23",
  "TabooList22",
  "TabooList21",
  "TabooList20",
  "TabooList19",
  "TabooList18",
  "TabooList16",
  "TabooList15",
]

export function displayTabooList(taboo: TabooList): string {
  switch (taboo) {
    case "TabooList15": return "1.5 (Apr 23, 2019)"
    case "TabooList16": return "1.6 (Sep 27, 2019)"
    case "TabooList18": return "1.8 (Oct 15, 2020)"
    case "TabooList19": return "1.9 (Jun 28, 2021)"
    case "TabooList20": return "2.0 (Aug 26, 2022)"
    case "TabooList21": return "2.1 (Aug 30, 2023)"
    case "TabooList22": return "2.2 (Feb 20, 2024)"
    case "TabooList23": return "2.3 (Oct 24, 2024)"
    case "TabooList24": return "2.4 (Jul 11, 2025)"
    case "TabooList25": return "2.5 (Feb 21, 2026)"
    case "TabooListGrimoire12": return "Arkham Grimoire v1.2"
    default: return "Unknown Taboo List"
  }
}

function tabooListIdToTabooList(tabooId: number): TabooList | null {
  switch (tabooId) {
    case 1: return "TabooList15"
    case 2: return "TabooList16"
    case 3: return "TabooList18"
    case 4: return "TabooList19"
    case 5: return "TabooList20"
    case 6: return "TabooList21"
    case 7: return "TabooList22"
    case 8: return "TabooList23"
    case 9: return "TabooList24"
    case 10: return "TabooList25"
    /* Unconfirmed: the Grimoire v1.2 list had no upstream id when it was added, so 11 is the next
     * unused number. Must match `fromTabooId` in Arkham/Taboo/Types.hs. */
    case 11: return "TabooListGrimoire12"
    default: return null
  }
}

export function displayTabooId(tabooId: number): string {
  const taboo = tabooListIdToTabooList(tabooId)
  return taboo ? displayTabooList(taboo) : "Unknown Taboo List"
}

/* Whether a card playing under `playing` is subject to an entry printed on
 * `printedOn`. The lists are cumulative -- each one restates the previous --
 * which the engine expresses as `playing >= printedOn`; `allTabooLists` is
 * newest first, so the indices run the other way. */
export function tabooApplies(playing: TabooList | null | undefined, printedOn: TabooList): boolean {
  if (!playing) return false
  const a = allTabooLists.indexOf(playing)
  const b = allTabooLists.indexOf(printedOn)
  return a !== -1 && b !== -1 && a <= b
}
