<!-- Einheitliche Titelleiste der Banking-Dialoge: Akzentfarbe, Symbol, Schließen-Kreuz -->
<template>
    <v-card-title class="bank-dialog-head d-flex align-center">
        <v-icon v-if="icon" class="mr-3" size="26">{{ icon }}</v-icon>
        <span class="bank-dialog-head__title"><slot>{{ title }}</slot></span>
        <v-spacer />
        <v-btn
            icon="mdi-close"
            size="x-small"
            variant="text"
            :title="t('BankingView.common.close')"
            :aria-label="t('BankingView.common.close')"
            @click="$emit('close')"
        />
    </v-card-title>
</template>

<script setup>
import { useI18n } from 'vue-i18n'

defineProps({
    title: { type: String, default: '' },
    icon:  { type: String, default: '' },
})
defineEmits(['close'])
const { t } = useI18n()
</script>

<style scoped>
.bank-dialog-head {
    background: rgb(var(--v-theme-primary));
    color: rgb(var(--v-theme-on-primary));
    padding: 14px 12px 14px 20px;
    font-size: 1.15rem;
    font-weight: 600;
}
.bank-dialog-head__title {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}
.bank-dialog-head :deep(.v-btn) {
    color: rgb(var(--v-theme-on-primary));
    width: 36px;
    height: 36px;
}
.bank-dialog-head :deep(.v-btn .v-icon) {
    font-size: 22px;
}
</style>
