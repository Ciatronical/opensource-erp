<template>
  <v-app-bar color="appbar" elevation="1" density="comfortable" aria-label="OpensourceERP Theme Navbar">
    <v-toolbar-title class="text-h6">
      <router-link :to="{ name: 'startup' }" class="text-decoration-none text-primary">OpensourceERP</router-link>
    </v-toolbar-title>
  </v-app-bar>
  <v-container>
    <v-row justify="center" class="pt-4">
      <v-col cols="12" class="login-col">
        <v-card variant="outlined" class="border-md">
          <v-card-title class="pb-5">
            <strong>{{ t('LoginView.title') }}</strong>
          </v-card-title>

          <v-card-text>
            <v-form @submit.prevent="login">
              <v-text-field
                id="login-name" v-model="username" :label="t('LoginView.username')" autocomplete="username" autofocus
                variant="outlined" density="comfortable" class="mb-3"
                @focus="clearError" @keydown="clearError"
              />
              <password-field
                id="login-password" v-model="password" :label="t('LoginView.password')" autocomplete="current-password"
                variant="outlined" density="comfortable"
                @focus="clearError" @keydown="clearError"
              />
              <v-select
                id="client" v-model="clientCode" :items="clientItems" item-title="name" item-value="code"
                :label="t('LoginView.client')" variant="outlined" density="comfortable" class="pt-3"
                @update:modelValue="clearError"
              />
              <v-checkbox
                id="remember-me" v-model="rememberMe" :label="t('LoginView.rememberMe')"
                density="compact" hide-details class="mt-0"
              />
              <ErrorView :message="errorMessage" :type="errorType" @clear="clearError" />
              <v-btn type="submit" color="primary" class="mt-3" :loading="loading">
                {{ t('LoginView.button') }}
              </v-btn>
            </v-form>
          </v-card-text>

          <v-divider />

          <v-card-text class="text-center">
            <router-link :to="{ name: 'datenschutz' }" class="text-caption text-grey text-decoration-none">
              {{ t('LoginView.privacy') }}
            </router-link>
            <span class="text-caption text-grey mx-2 update-trigger" @click="runUpdate">|</span>
            <router-link :to="{ name: 'datenloeschung' }" class="text-caption text-grey text-decoration-none">
              {{ t('LoginView.dataDeletion') }}
            </router-link>
            <span class="text-caption text-grey mx-2">|</span>
            <router-link :to="{ name: 'about' }" class="text-caption text-grey text-decoration-none">
              {{ t('AboutView.title') }}
            </router-link>
            <div v-if="oserp_version" class="mt-2">
              <v-chip :to="{ name: 'about' }" variant="flat" color="primary" class="font-weight-bold">
                {{ t('AboutView.version', { version: oserp_version }) }}
              </v-chip>
            </div>
            <v-alert v-if="updateLoading" type="info" variant="tonal" density="compact" class="mt-3">
              <v-progress-linear indeterminate color="info" class="mb-1" />
              {{ t('LoginView.updateButton') }}…
              <div class="text-body-2 mt-1">{{ t('LoginView.updateHint') }}</div>
            </v-alert>
            <v-alert v-if="updateSuccess" type="success" variant="tonal" density="compact" class="mt-3">
              {{ t('LoginView.updateSuccess') }}
            </v-alert>
            <v-alert v-if="updateError" type="error" variant="tonal" closable density="compact" class="mt-3" @click:close="updateError = ''">
              {{ updateError }}
            </v-alert>
          </v-card-text>
        </v-card>
      </v-col>
    </v-row>
  </v-container>
</template>

<script>
import { ref, onMounted } from 'vue'
import { useRouter, useRoute } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { oserpStore } from '@/core/stores/oserp.store.js'
import PasswordField from '@/core/components/password-field.vue'
import ErrorView from '@/core/components/messages/error.view.vue'
import { ApiError } from '@/core/utils/error.js';
import { AuthStatus } from '@/core/constants/auth.js';
import * as alerts from '@/core/utils/alerts.js';

export default {
  name: 'LoginView',
  components: { ErrorView, PasswordField },
  setup() {
    const { t, te } = useI18n()

    // Fehlercode des Backends übersetzen; unbekannte Codes bekommen den
    // allgemeinen Satz statt des blanken Schlüssels
    const loginError = (code) => {
      const key = `LoginView.${code}`
      return code && te(key) ? t(key) : t('LoginView.ERROR')
    }
    const router = useRouter()
    const route  = useRoute()
    const oserp  = oserpStore()

    // Form-State
    const username    = ref('')
    const password    = ref('')
    const clientCode  = ref(null)
    const clientItems = ref([])
    const rememberMe  = ref(false)

    // UI-State
    const loading      = ref(false)
    const errorMessage = ref('')
    const errorType    = ref('warning')

    // Update-State
    const updateLoading = ref(false)
    const updateSuccess = ref(false)
    const updateError   = ref('')
    const updateErrorObj = ref(null)

    const clearError = () => {
      errorMessage.value = ''
      errorType.value = 'warning'
    }

    const setDefaultClient = (list) => {
      const preferred = list.find(c => c.is_default)
      clientCode.value = preferred ? preferred.code : (list[0]?.code ?? null)
    }

    onMounted(async () => {
      try {
        const { clients, is_demo } = await oserp.fetchClients()
        clientItems.value = clients || []
        setDefaultClient(clientItems.value)

        // Demo-Modus: Zugangsdaten automatisch eintragen
        if (is_demo) {
          username.value = 'demo'
          password.value = 'demo'
        }
      } catch (e) {
        console.error('oserp.fetchClients error:', e)
        clientItems.value = []
        clientCode.value  = null
        if( e instanceof ApiError ) {
          alerts.error(loginError(e.code))
            .then(async (result) => {
                if (result.isConfirmed) {
                    window.location.reload();
                }
            });
        }
        errorMessage.value = t('LoginView.ERROR_LOADING_CLIENTS')
        errorType.value    = 'error'
      }
    })

    // Schema-Mismatch: Tabelle/Spalte/Funktion fehlt in DB -> Update-Skript kann das beheben.
    // PG-SQLSTATE: 42703 = undefined column, 42P01 = undefined table, 42883 = undefined function.
    const isSchemaMismatchError = (err) => {
      if (err?.code !== 'API_DATABASE_ERROR') return false
      const msg = err?.message || ''
      return msg.includes('SQLSTATE[42703]') || msg.includes('SQLSTATE[42P01]') || msg.includes('SQLSTATE[42883]')
    }

    const login = async (isRetry = false) => {
      // Kein zweiter Versuch, solange Anmeldung oder Update laufen — ein
      // doppelter Klick startete sonst zwei Updates hintereinander
      if (isRetry !== true && (loading.value || updateLoading.value)) return
      clearError()
      if (!username.value || !password.value) {
        errorMessage.value = t('LoginView.EMPTY_FIELDS')
        errorType.value    = 'warning'
        return
      }

      loading.value = true
      try {
        const result = await oserp.login(username.value, password.value, clientCode.value, rememberMe.value)

        // Upstall-Dateien neuer als das Schema (Prüfsumme in defaults_oserp weicht ab):
        // wie beim Fehler "Spalte/Tabelle fehlt" das Update ausführen und einmal neu
        // anmelden. Beim zweiten Mal nicht erneut — ein dauerhaft scheiterndes Update
        // liefe sonst in eine Schleife; dann geht es mit dem alten Stand weiter.
        if (result === AuthStatus.UPDATE_REQUIRED && isRetry !== true) {
          loading.value = false
          const ok = await runUpdate()
          if (ok) {
            await login(true)
            return
          }

          // Ein anderer Lauf ist noch nicht fertig: gleich erneut anmelden, dann
          // ist die Datenbank meist schon aktuell
          if (updateErrorObj.value?.code === 'SCHEMA_UPDATE_RUNNING') {
            errorMessage.value = updateError.value
            errorType.value    = 'error'
            return
          }

          // Die Anmeldung selbst ist gelungen, die Sitzung steht. Wie beim
          // Firmenwechsel mit dem alten Stand weiterarbeiten statt auf der
          // Anmeldeseite festzuhängen — jeder neue Versuch startete sonst
          // dasselbe scheiternde Update. Dialog statt Einblendung, damit der
          // Hinweis gelesen wird; die Einzelheiten stehen aufklappbar darunter.
          await alerts.error(
            t('LoginView.updateFailedContinue'),
            t('LoginView.updateFailedTitle'),
            updateErrorObj.value instanceof ApiError ? updateErrorObj.value : false
          )
          updateError.value = ''
        }

        // redirect ist ein vom Router selbst erzeugter fullPath (Guard), sonst Startseite
        const redirectPath = route.query.redirect
        router.replace(redirectPath ? String(redirectPath) : { name: 'startup' })
      } catch (err) {
        // Template-Handler uebergeben Event-Objekte; deshalb strikter Vergleich auf true
        if (isRetry !== true && isSchemaMismatchError(err)) {
          loading.value = false
          const ok = await runUpdate()
          if (ok) {
            await login(true)
            return
          }
          errorMessage.value = updateError.value || t('LoginView.updateError')
          errorType.value    = 'error'
          return
        }
        errorMessage.value = loginError(err?.code)
        errorType.value    = 'error'
      } finally {
        loading.value = false
      }
    }

    // Aktualisiert die Auth-Datenbank und genau die Firma, in die sich der
    // Benutzer gerade anmeldet — die übrigen holen ihr Update bei ihrer
    // eigenen Anmeldung. Der Mandant wird ausdrücklich mitgegeben, damit
    // nicht die Sitzung entscheidet, welche Datenbank aktualisiert wird: in
    // einem zweiten Browsertab steht sie womöglich auf einer anderen Firma.
    const runUpdate = async () => {
      updateLoading.value = true
      updateSuccess.value = false
      updateError.value   = ''
      updateErrorObj.value = null

      try {
        await oserp.updateClientSchema(clientCode.value)
        updateSuccess.value = true
        return true
      } catch (error) {
        console.error('Fehler beim Update:', error)
        updateErrorObj.value = error
        updateError.value = error?.code === 'SCHEMA_UPDATE_RUNNING'
          ? t('LoginView.updateRunning')
          : t('LoginView.updateError')
        return false
      } finally {
        updateLoading.value = false
      }
    }

    // Fortlaufende Versionsnummer aus version.json, von Vite beim Bau eingesetzt
    const oserp_version = __OSERP_VERSION__

    return {
      t, oserp_version, username, password, clientCode, clientItems, rememberMe,
      loading, errorMessage, errorType, clearError, login,
      updateLoading, updateSuccess, updateError, runUpdate
    }
  }
}
</script>

<style scoped>
.text-primary { color: var(--v-theme-primary) !important; }
.update-trigger { cursor: default; user-select: none; }
/* Volle Breite auf dem Handy, sonst feste, angenehme Kartenbreite auf jedem Monitor */
.login-col { max-width: 520px; }
</style>
