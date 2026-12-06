<script lang="ts" setup>
/* The one screen of the single sign-on flow a person actually sees.
 *
 * The backend's /oauth2/authorize validates the relying party's request and
 * sends the browser here with the query string untouched; this asks the API
 * what is being requested, shows it, and on approval asks for an authorization
 * code and goes where the API says.
 *
 * The screen is here rather than in the API because this is where being signed
 * in means something: the route is `requiresAuth`, so arriving without a
 * session goes through the ordinary sign-in page and comes back, and the API
 * never has to grow a login form of its own.
 *
 * Nothing on this page builds a URL. Both the approval and the refusal navigate
 * to an address the server returned, because the server is the only side that
 * has checked the redirect URI against what the relying party registered.
 */
import { computed, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import api from '@/api'

type Consent = {
  ok: boolean
  error?: string
  clientName?: string
  scopes?: string[]
  username?: string
  email?: string
  admin?: boolean
  eligible?: boolean
  ineligibleReason?: string | null
  cancelUrl?: string
}

const route = useRoute()
const { t } = useI18n()

const consent = ref<Consent | null>(null)
const loading = ref(true)
const failure = ref<string | null>(null)
const approving = ref(false)

/* The authorization request, exactly as it arrived. Passed back to the API
 * unread: the parameters mean something to the relying party and to the
 * server's own checks, and a screen that edited them would be changing what it
 * is asking consent for. */
const request = computed(() => {
  const params: Record<string, string> = {}
  for (const [key, value] of Object.entries(route.query)) {
    if (typeof value === 'string') params[key] = value
  }
  return params
})

const details = computed(() => {
  const c = consent.value
  if (!c?.ok) return []
  const rows = [{ label: t('sso.detailAccount'), value: c.username ?? '' }]
  if (c.scopes?.includes('email')) rows.push({ label: t('sso.detailEmail'), value: c.email ?? '' })
  rows.push({
    label: t('sso.detailRole'),
    value: c.admin ? t('sso.roleAdmin') : t('sso.roleMember'),
  })
  return rows
})

/* Keyed on the query, not just on mounting. Arriving from the forge is a fresh
   page load, but a second authorization request that only changes the query
   reuses this component -- and a screen that names one application while
   approving another is worse than no screen at all. */
watch(
  () => route.fullPath,
  async () => {
    loading.value = true
    failure.value = null
    consent.value = null
    try {
      const { data } = await api.get<Consent>('oauth2/consent', { params: request.value })
      consent.value = data
    } catch {
      failure.value = t('sso.loadFailed')
    } finally {
      loading.value = false
    }
  },
  { immediate: true },
)

async function approve() {
  approving.value = true
  failure.value = null
  try {
    const { data } = await api.post<{ redirectTo: string }>('oauth2/consent', request.value)
    window.location.href = data.redirectTo
  } catch (error: unknown) {
    const described = (error as { response?: { data?: { error_description?: string } } })?.response
    failure.value = described?.data?.error_description ?? t('sso.approveFailed')
    approving.value = false
  }
}

function decline() {
  const url = consent.value?.cancelUrl
  if (url) window.location.href = url
}
</script>

<template>
  <div class="consent">
    <p v-if="loading" class="muted">{{ $t('sso.loading') }}</p>

    <template v-else-if="consent?.ok">
      <h1>{{ $t('sso.title', { client: consent.clientName }) }}</h1>
      <p class="lead">{{ $t('sso.lead', { client: consent.clientName }) }}</p>

      <dl>
        <template v-for="row in details" :key="row.label">
          <dt>{{ row.label }}</dt>
          <dd>{{ row.value }}</dd>
        </template>
      </dl>

      <p class="note">{{ $t('sso.note') }}</p>

      <p v-if="consent.eligible === false" class="error">{{ consent.ineligibleReason }}</p>
      <p v-if="failure" class="error">{{ failure }}</p>

      <div class="actions">
        <button class="secondary" :disabled="approving" @click="decline">
          {{ $t('sso.decline') }}
        </button>
        <button :disabled="approving || consent.eligible === false" @click="approve">
          {{ approving ? $t('sso.approving') : $t('sso.approve') }}
        </button>
      </div>
    </template>

    <template v-else>
      <h1>{{ $t('sso.badRequestTitle') }}</h1>
      <!-- The reason, verbatim: every one of these is something misconfigured
           at the relying party, and the person reading it is the one who can
           pass it on. -->
      <p class="error">{{ consent?.error ?? failure ?? $t('sso.loadFailed') }}</p>
      <div class="actions">
        <router-link class="button secondary" to="/">{{ $t('sso.goHome') }}</router-link>
      </div>
    </template>
  </div>
</template>

<style scoped>
.consent {
  margin: 10vh auto 0;
  width: min(90vw, 480px);
  background: var(--box-background);
  border: 1px solid var(--box-border);
  border-radius: 5px;
  padding: 25px 30px 30px;
  /* Said outright: nothing above this route sets a colour, and the body's
     default is near-black, which on this panel is unreadable. */
  color: var(--text);
}

h1 {
  margin: 0 0 10px;
  font-size: 1.4em;
}

.lead {
  margin: 0 0 20px;
}

.muted {
  text-align: center;
  opacity: 0.7;
}

dl {
  display: grid;
  grid-template-columns: auto 1fr;
  gap: 6px 15px;
  margin: 0 0 20px;
  padding: 15px;
  background: rgba(0, 0, 0, 0.2);
  border-radius: 5px;
}

dt {
  opacity: 0.7;
}

dd {
  margin: 0;
  overflow-wrap: anywhere;
}

.note {
  font-size: 0.9em;
  opacity: 0.7;
  margin: 0 0 20px;
}

.actions {
  display: flex;
  gap: 10px;
}

button, .button {
  flex: 1;
  outline: 0;
  padding: 15px;
  background: var(--button-1);
  text-transform: uppercase;
  color: white;
  border: 0;
  border-radius: 3px;
  text-align: center;
  text-decoration: none;
  cursor: pointer;
  &:hover:not(:disabled) {
    background: var(--button-1-highlight);
  }
  &:disabled {
    opacity: 0.5;
    cursor: default;
  }
}

button.secondary, .button.secondary {
  background: var(--button);
  &:hover:not(:disabled) {
    background: var(--button-highlight);
  }
}

.error {
  background: #e3cccd;
  color: #900000;
  border-radius: 5px;
  margin: 0 0 15px;
  padding: 10px 12px;
}
</style>
