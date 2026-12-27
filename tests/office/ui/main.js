// tests/office/ui/main.js
//
// Kleinste Seite, die den Editor-Rahmen des Dateimanagers (file-editor.vue)
// so einbindet wie die App: gleiche Vuetify-Einstellungen, gleiche Sprachdateien,
// gleiche Stile. Der Testlauf (run.mjs) bedient sie in einem echten Browser.

import { createApp } from 'vue'
import { createPinia } from 'pinia'
import i18n, { loadLocaleMessages } from '@/i18n'
import 'vuetify/styles'
import { createVuetify } from 'vuetify'
import { de, en } from 'vuetify/locale'
import '@mdi/font/css/materialdesignicons.css'
import '@/core/styles/tokens.css'
import '@/style.css'
import Harness from './harness.vue'

const app = createApp(Harness)
app.use(createPinia())
app.use(i18n)
app.use(createVuetify({ locale: { locale: 'de', fallback: 'en', messages: { de, en } } }))

i18n.global.locale.value = 'de'
loadLocaleMessages('de').then(() => loadLocaleMessages('en')).then(() => {
    app.mount('#app')
    window.__ready = true
})
