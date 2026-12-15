<!--
    tests/office/ui/harness.vue

    Rahmen für den Oberflächentest: der Editor des Dateimanagers ohne den
    Dateimanager drumherum. window.__open(pfad) öffnet eine Datei.
-->
<template>
    <v-app>
        <v-main>
            <FileEditor ref="editor" :target="target" :get-path="() => 'local://test'" @changed="changed++" />
            <ul class="harness__toasts">
                <li v-for="item in toastItems" :key="item.id" :data-icon="item.icon">{{ item.title }} {{ item.text }}</li>
            </ul>
        </v-main>
    </v-app>
</template>

<script>
import { ref } from 'vue'
import FileEditor from '@/core/components/filemanager/file-editor.vue'
import { toastItems } from '@/core/utils/toasts.js'

export default {
    name: 'EditorHarness',
    components: { FileEditor },
    setup() {
        const editor = ref(null)
        const changed = ref(0)
        const target = { cv_id: 1126, src: 'C' }
        window.__open = (path) => editor.value.open(path)
        window.__toasts = () => toastItems.map((item) => ({ icon: item.icon, title: item.title, text: item.text }))
        return { editor, changed, target, toastItems }
    },
}
</script>

<style scoped>
.harness__toasts {
    position: fixed;
    right: 0;
    bottom: 0;
    z-index: 99999;
    font-size: 12px;
}
</style>
