<!-- Der Umsatz, um den es im Dialog geht: Betrag, Gegenseite, Datum, Zweck -->
<template>
    <div class="bank-tx">
        <div class="bank-tx__row">
            <span class="bank-tx__amount" :class="Number(transaction.amount) < 0 ? 'text-error' : 'text-success'">
                {{ formatCurrency(transaction.amount) }}
            </span>
            <span class="bank-tx__name">{{ transaction.remote_name || '—' }}</span>
            <v-spacer />
            <span class="bank-tx__date">{{ formatDate(transaction.transdate) }}</span>
        </div>
        <div v-if="transaction.purpose" class="bank-tx__purpose">{{ transaction.purpose }}</div>
    </div>
</template>

<script setup>
defineProps({ transaction: { type: Object, required: true } })
function formatCurrency(v) { return new Intl.NumberFormat('de-DE', { style: 'currency', currency: 'EUR' }).format(v || 0) }
function formatDate(d)     { return d ? new Date(d).toLocaleDateString('de-DE') : '—' }
</script>

<style scoped>
.bank-tx {
    margin: 16px 24px 0;
    padding: 12px 16px;
    border-radius: 14px;
    background: rgba(var(--v-theme-primary), 0.07);
    border-left: 6px solid rgb(var(--v-theme-primary));
}
.bank-tx__row { display: flex; align-items: baseline; gap: 12px; flex-wrap: wrap; }
.bank-tx__amount { font-size: 1.35rem; font-weight: 700; font-variant-numeric: tabular-nums; }
.bank-tx__name { font-size: 1.05rem; font-weight: 600; }
.bank-tx__date { font-size: 0.95rem; }
.bank-tx__purpose { margin-top: 4px; font-size: 0.95rem; line-height: 1.35; overflow-wrap: anywhere; }
</style>
