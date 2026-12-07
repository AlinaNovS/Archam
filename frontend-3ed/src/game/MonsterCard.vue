<script setup lang="ts">
import { computed } from 'vue'
import { firstGood, isBroken, markBroken } from '@/assets'
import { useGame } from '@/game/context'
import { zoom } from '@/game/overlays'
import Tok from '@/game/Tok.vue'
import { SHROUDED } from '@/game/util'
import type { Monster } from '@/types'

const props = defineProps<{ monster: Monster }>()
const ctx = useGame()

const m = computed(() => props.monster)
const name = computed(() => ctx.cardNameRaw(m.value.card) ?? 'Monster')
const ready = computed(() => m.value.state?.tag === 'Ready')
const engaged = computed(() => m.value.state?.tag === 'Engaged')
const code = computed(() => ctx.cardCode(m.value.card))
/* A monster printed on the back of a condition card -- the Vengeful Pursuer, the
Grim Spectre -- has one face and no second file, so its engaged and exhausted
sides fall back to it rather than 404ing to a bare name chip. */
const src = computed(() => firstGood(ctx.cardFace(m.value.card, !ready.value), ctx.cardFace(m.value.card, false))!)
const dmg = computed(() => m.value.damage ?? 0)
const title = computed(
  () =>
    `${name.value}${ready.value ? '' : engaged.value ? ' (engaged)' : ' (exhausted)'}${dmg.value ? ` · ${dmg.value} damage` : ''}`,
)
// a ready shrouded monster keeps its engaged/exhausted side hidden, and a
// one-faced monster has no other side to turn to
const other = computed(() => {
  if (SHROUDED.has(code.value) && ready.value) return null
  const o = ctx.cardFace(m.value.card, ready.value)
  return o === src.value || isBroken(o) ? null : o
})
const open = () => (other.value ? zoom(src.value, other.value) : zoom(src.value))
const defeat = () => void ctx.debugAction('DebugDefeatMonster', m.value.card)
const setDamage = (n: number) => void ctx.debugAction('DebugSetMonsterDamage', [m.value.card, n])
</script>

<template>
  <span
    :data-mon="m.card"
    :data-card="m.card"
    :style="{ viewTransitionName: `mon-${m.card}` }"
    class="mon-card"
    :class="[{ engaged, 'no-art': isBroken(src) }, ctx.marks(['mon', m.card], ['card', m.card])]"
    :title="title"
    @click.stop="open"
  >
    <img v-if="!isBroken(src)" :src="src" alt="" @error="markBroken(src)" /><span class="chip mon">{{
      name.slice(0, 10)
    }}</span
    ><span v-if="dmg" class="mon-dmg"><Tok name="damage" :count="dmg" :title="`${dmg} damage`" :size="22" always /></span
    ><span v-if="ctx.dbgOn.value" class="mon-dbg" @click.stop
      ><button :disabled="!dmg" title="One less damage" @click.stop="setDamage(dmg - 1)">&minus;</button
      ><button title="One more damage" @click.stop="setDamage(dmg + 1)">+</button
      ><button class="defeat" :title="`Defeat ${name}`" @click.stop="defeat">&#x2715;</button></span
    >
  </span>
</template>
