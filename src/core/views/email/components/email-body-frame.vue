<!-- src/core/views/email/components/email-body-frame.vue -->
<!--
    Inhalt einer E-Mail anzeigen.

    HTML-Nachrichten laufen in einem iframe ohne Skripte (sandbox ohne
    allow-scripts) und mit eigener Content-Security-Policy: Was die Nachricht
    mitbringt, kann die Anwendung nicht anfassen. Bilder von fremden Servern
    (Zählpixel) bleiben gesperrt, bis der Benutzer sie freigibt (allowRemote).
    Eingebettete Bilder (cid:) kommen aus den Anhängen.
-->
<template>
    <iframe
        v-if="html"
        ref="frame"
        class="email-frame"
        sandbox="allow-same-origin allow-popups allow-popups-to-escape-sandbox"
        :srcdoc="srcdoc"
        :style="{ height: height + 'px' }"
        :title="title"
        @load="onLoad"
    />
    <pre v-else class="email-text">{{ text }}</pre>
</template>

<script setup>
import { computed, ref, onBeforeUnmount } from 'vue'

const props = defineProps({
    html: { type: String, default: '' },
    text: { type: String, default: '' },
    attachments: { type: Array, default: () => [] },
    allowRemote: { type: Boolean, default: false },
    title: { type: String, default: '' },
})

const frame = ref(null)
const height = ref(200)
let observer = null

const srcdoc = computed(() => {
    let html = props.html
    // Eingebettete Bilder: cid:<content-id> → Daten aus dem Anhang
    html = html.replace(/(["'(])cid:([^"')\s>]+)/gi, (match, lead, cid) => {
        const att = props.attachments.find(a => a.content_id && a.content_id === cid)
        return att ? `${lead}data:${att.content_type || 'image/png'};base64,${att.content_base64}` : match
    })
    const imgSrc = props.allowRemote ? 'data: https: http:' : 'data:'
    const csp = `default-src 'none'; img-src ${imgSrc}; style-src 'unsafe-inline'; font-src data:`
    const head = `<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="${csp}">`
        + '<base target="_blank">'
        + '<style>html{color-scheme:light}body{margin:0;padding:12px;font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;'
        + 'font-size:14px;line-height:1.5;color:#1f2937;background:#fff;overflow-wrap:anywhere}'
        + 'img{max-width:100%;height:auto}table{max-width:100%}pre{white-space:pre-wrap}'
        + 'blockquote{margin:0 0 0 8px;padding-left:10px;border-left:3px solid #d1d5db;color:#4b5563}</style>'
    return `<!doctype html><html><head>${head}</head><body>${html}</body></html>`
})

function measure() {
    const doc = frame.value?.contentDocument
    if (!doc?.documentElement) return
    height.value = Math.max(80, Math.ceil(doc.documentElement.scrollHeight))
}

function onLoad() {
    measure()
    observer?.disconnect()
    const body = frame.value?.contentDocument?.body
    if (body && typeof ResizeObserver !== 'undefined') {
        // Nachgeladene Bilder ändern die Höhe
        observer = new ResizeObserver(measure)
        observer.observe(body)
    }
}

onBeforeUnmount(() => observer?.disconnect())
</script>

<style scoped>
.email-frame {
    display: block;
    width: 100%;
    border: 0;
    background: var(--oserp-paper);
}

.email-text {
    margin: 0;
    padding: var(--oserp-gap);
    white-space: pre-wrap;
    overflow-wrap: anywhere;
    font-family: inherit;
    font-size: 0.875rem;
    line-height: 1.5;
}
</style>
