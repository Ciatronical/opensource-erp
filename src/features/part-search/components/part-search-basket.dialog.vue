<!-- src/features/part-search/components/part-search-basket.dialog.vue -->
<!-- Bestellkorb der Online-Teilesuche als Dialog, zum Beispiel direkt aus der Suchkarte -->
<template>
    <v-dialog :model-value="modelValue" max-width="68.75rem" scrollable @update:model-value="v => emit('update:modelValue', v)">
        <v-card>
            <!-- Kopf mit dem Seitenkopf-Baustein; die Seite „Bestellkorb“ zeigt denselben -->
            <div class="ps-basket-dialog__head">
                <page-header>
                    <template #title>
                        <v-icon size="small" class="ps-basket-dialog__icon">mdi-cart-outline</v-icon>
                        {{ t('PartSearch.basket.title') }}
                    </template>
                    <template #actions>
                        <v-btn
                            size="small" variant="text" prepend-icon="mdi-open-in-new"
                            :title="t('PartSearch.basket.openPage')" :aria-label="t('PartSearch.basket.openPage')" @click="openPage"
                        >{{ t('PartSearch.basket.openPage') }}</v-btn>
                        <v-btn icon="mdi-close" variant="text" size="small" :title="t('PartSearch.close')" :aria-label="t('PartSearch.close')" @click="emit('update:modelValue', false)" />
                    </template>
                </page-header>
            </div>
            <v-divider />
            <v-card-text>
                <!-- Erst beim Öffnen einhängen, damit der Korb jedes Mal frisch geladen wird -->
                <part-search-basket v-if="modelValue" />
            </v-card-text>
            <v-divider />
            <v-card-actions>
                <v-spacer />
                <v-btn variant="text" :title="t('PartSearch.close')" :aria-label="t('PartSearch.close')" @click="emit('update:modelValue', false)">{{ t('PartSearch.close') }}</v-btn>
            </v-card-actions>
        </v-card>
    </v-dialog>
</template>

<script setup>
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import PageHeader from '@/core/components/layout/page-header.vue'
import PartSearchBasket from './part-search-basket.vue'

defineProps({ modelValue: { type: Boolean, default: false } })
const emit = defineEmits(['update:modelValue'])
const { t } = useI18n()
const router = useRouter()

function openPage() {
    emit('update:modelValue', false)
    router.push({ name: 'part-search-basket' })
}
</script>

<style scoped>
.ps-basket-dialog__head {
    padding: 0 var(--oserp-gap-lg);
}

.ps-basket-dialog__icon {
    margin-inline-end: var(--oserp-gap-sm);
}
</style>
