<!-- src/core/views/startup/startup.view.vue -->

<template>
  <NavbarView :message="message" :messages="messages" />

  <CrmView v-if="crmView" />
  <v-container class="pt-5" v-else>
    <!-- KI-Trading: Kapitalentwicklung auf einen Blick (nur mit aktiver Erweiterung) -->
    <v-row v-if="tradingEnabled" justify="center" class="mb-2">
      <v-col cols="12" sm="8" md="8" lg="8" xl="9">
        <TradingDashboardCard />
      </v-col>
    </v-row>
    <v-row justify="center" align="stretch" class="text-center">
      <v-col cols="12" sm="8" md="8" lg="8" xl="3" v-for="card in cards" :key="card.title">
        <v-card
          variant="outlined"
          elevation="1"
          class="d-flex flex-column h-100"
          :to="card.to"
          :link="!!card.to"
        >
          <v-card-title class="py-3 bg-secondary text-white">
            <h4 class="m-0">{{ card.title }}</h4>
          </v-card-title>
          <v-card-text class="flex-grow-1">
            <!-- Menü ohne Untereinträge: nur das Symbol, die Karte selbst ist der Link -->
            <div v-if="!card.items" class="d-flex align-center justify-center py-6">
              <v-icon size="48" color="secondary">{{ card.icon }}</v-icon>
            </div>
            <v-list v-else density="comfortable">
              <template v-for="(item, i) in card.items" :key="i">
                <v-divider v-if="item === '-'" class="my-2" />
                <v-list-item
                  v-else
                  :title="item.title"
                  :to="item.to"
                  :link="!!item.to || !!item.action"
                  @click="onAction(item)"
                />
              </template>
            </v-list>
          </v-card-text>
        </v-card>
      </v-col>
    </v-row>
  </v-container>
</template>

<script>
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import CrmView from '@/core/components/crmview/crm.view.vue'
import { ref, computed, defineAsyncComponent } from 'vue'
import { oserpStore } from '@/core/stores/oserp.store.js'
import { useNavigationCards } from '@/core/composables/navigation.cards.js'
import { toggleChatPanel } from '@/core/composables/useChat.js'
import { openScheduledList } from '@/core/composables/useScheduled.js'
import { useViewHistory } from '@/core/composables/useViewHistory.js'
import { entityRoute } from '@/core/constants/routes.js'

export default {
  name: 'StartupView',
  components: {
    NavbarView,
    CrmView,
    // Erst laden, wenn die Erweiterung aktiv ist — sonst bleibt der Code aus dem Start-Bundle
    TradingDashboardCard: defineAsyncComponent(() => import('@/features/trading/components/trading.dashboard-card.vue'))
  },

  props: {
    // alte API (einzelne Nachricht)
    message: {
      type: Object,
      default: () => ({ title: '', description: '', type: 'info' })
    },
    // neue API (mehrere Nachrichten)
    messages: {
      type: Array,
      default: () => []
    },
    // ob die Ansicht für Kunden/Lieferanten genutzt wird
    crmView: {
      type: Boolean,
      default: false
    },
    // optionale ID (z.B. Kunden-/Lieferanten-ID)
    id: {
      type: Number,
      default: null
    },
    // C = Kunde, V = Lieferant
    src: {
      type: String,
      default: 'C'
    }
  },

  setup(props) {
    const id = ref(props.id)
    const oserp = oserpStore()
    const { cards } = useNavigationCards()

    if(null !== id.value) {
      const { saveToHistory } = useViewHistory()
      oserp.fetchCustomerOrVendor(id.value, props.src).then(() => {
        // Aufgerufenen Kunden/Lieferanten im "Zuletzt besucht"-Verlauf merken
        const profile = oserp.customer_vendor?.profile
        if (!profile?.id || Number(profile.id) !== Number(id.value)) return
        const type = (profile.src || props.src) === 'V' ? 'vendor' : 'customer'
        saveToHistory({
          type,
          id: profile.id,
          title: profile.name || '',
          subtitle: [profile.customernumber || profile.vendornumber, profile.city].filter(Boolean).join(' · '),
          route: entityRoute(type, profile.id)
        })
      })
    } else if (props.crmView) {
      // CRM-Ansicht ohne explizite ID (z.B. nach router.back() von Faktura/Fahrzeug):
      // Aktuellen Kunden/Lieferanten neu laden, damit neue Dokumente/Fahrzeuge sichtbar sind.
      const profile = oserp.customer_vendor?.profile
      if (profile?.id) {
        oserp.fetchCustomerOrVendor(profile.id, profile.src || 'C')
      }
    }

    const tradingEnabled = computed(() => oserp.isExtensionEnabled('trading'))

    // Menüpunkte ohne eigene Seite: Chatfenster, Liste der geplanten Nachrichten
    const onAction = (item) => {
      if (item.action === 'chat') toggleChatPanel()
      else if (item.action === 'scheduled') openScheduledList()
    }

    return { cards, onAction, tradingEnabled }
  }
}
</script>