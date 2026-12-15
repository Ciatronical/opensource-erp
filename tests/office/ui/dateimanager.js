// tests/office/ui/dateimanager.js
//
// Kleinste Seite, die den Dokumente-Tab (files.tab.vue) so einbindet wie die
// App: Dateimanager samt Hülle für Hochladen, Hineinziehen und Einfügen.
// Der Testlauf (dateimanager.mjs) bedient sie in einem echten Browser.

import { createApp, h } from 'vue'
import { createPinia } from 'pinia'
import i18n, { loadLocaleMessages } from '@/i18n'
import 'vuetify/styles'
import { createVuetify } from 'vuetify'
import { VApp, VMain } from 'vuetify/components'
import { de, en } from 'vuetify/locale'
import '@mdi/font/css/materialdesignicons.css'
import '@/core/styles/tokens.css'
import '@/style.css'
import FilesTab from '@/core/views/customer-vendor/tabs/files.tab.vue'
import { toastItems } from '@/core/utils/toasts.js'

const app = createApp({
    render: () => h(VApp, null, () => h(VMain, null, () => h(FilesTab, { cvId: 1126, src: 'C' }))),
})
app.use(createPinia())
app.use(i18n)
app.use(createVuetify({ locale: { locale: 'de', fallback: 'en', messages: { de, en } } }))

window.__toasts = () => toastItems.map((item) => ({ icon: item.icon, title: item.title, text: item.text }))

i18n.global.locale.value = 'de'
loadLocaleMessages('de').then(() => loadLocaleMessages('en')).then(() => {
    app.mount('#app')
    window.__ready = true
})
