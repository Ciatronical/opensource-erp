<!-- src/core/views/whatsapp/whatsapp.view.vue -->
<template>
    <NavbarView />
    <v-container class="wa-page wa-theme" fluid>
        <page-header>
            <template #title>
                <v-icon class="wa-page__logo">mdi-whatsapp</v-icon>
                {{ t('WhatsAppView.title') }}
            </template>
            <template #actions>
                <!-- Später senden: eigene geplante Nachrichten -->
                <scheduled-button />
                <v-btn color="primary" prepend-icon="mdi-message-plus-outline" :disabled="configError" @click="showCompose = true">
                    {{ t('WhatsAppView.compose') }}
                </v-btn>
            </template>
        </page-header>

        <!-- Nicht konfiguriert -->
        <v-alert v-if="configError" type="warning" variant="tonal" density="compact" class="mb-3">
            {{ t('WhatsAppView.noConfig') }}
        </v-alert>

        <template v-else>
            <v-row>
                <!-- Linke Spalte: Konversationen -->
                <v-col cols="12" md="4">
                    <section-card :title="t('WhatsAppView.conversations')" icon="mdi-forum-outline" plain>
                        <template #actions>
                            <v-btn icon="mdi-refresh" size="small" variant="text" :loading="loading" @click="loadConversations" />
                        </template>
                        <div class="wa-page__search">
                            <v-text-field
                                v-model="searchText"
                                :placeholder="t('WhatsAppView.search')"
                                prepend-inner-icon="mdi-magnify"
                                clearable
                                hide-details
                                @click:clear="searchText = ''"
                            />
                        </div>

                        <!-- Sammelaktionen bei Auswahl (wie in der E-Mail-Liste) -->
                        <div v-if="selection.size" class="conv-selbar">
                            <v-checkbox-btn
                                :model-value="selection.size === conversations.length"
                                :indeterminate="selection.size < conversations.length"
                                density="compact"
                                @update:model-value="toggleAllConversations"
                            />
                            <span class="conv-selbar__count">{{ t('WhatsAppView.selected', { count: selection.size }) }}</span>
                            <v-spacer />
                            <v-btn icon="mdi-email-open-outline" size="small" variant="text" :title="t('WhatsAppView.markRead')" :disabled="markingUnread" @click="setConversationsRead([...selection], true)" />
                            <v-btn icon="mdi-email-outline" size="small" variant="text" :title="t('WhatsAppView.markUnread')" :disabled="markingUnread" @click="setConversationsRead([...selection], false)" />
                            <v-btn icon="mdi-close" size="small" variant="text" :title="t('WhatsAppView.clearSelection')" @click="selection.clear()" />
                        </div>

                        <!-- Loading -->
                        <div v-if="loading && !conversations.length" class="wa-page__empty">
                            <v-progress-circular indeterminate />
                            <div class="mt-2">{{ t('WhatsAppView.loading') }}</div>
                        </div>

                        <!-- Leere Liste -->
                        <div v-else-if="!conversations.length && !loading" class="wa-page__empty">
                            <v-icon size="44" class="mb-2">mdi-chat-outline</v-icon>
                            <div>{{ t('WhatsAppView.noConversations') }}</div>
                        </div>

                        <!-- Konversationsliste -->
                        <v-list v-else density="compact" class="pa-0 wa-page__list">
                            <v-list-item
                                v-for="conv in conversations"
                                :key="conv.phone_number"
                                :active="selectedConv?.phone_number === conv.phone_number"
                                color="primary"
                                @click="selectConversation(conv)"
                                class="conv-list-item"
                                :class="{
                                    'conv-list-item--unread': conv.unread_count > 0,
                                    'conv-list-item--checked': selection.has(conv.phone_number),
                                }"
                            >
                                <template #prepend>
                                    <!-- Auswahlkästchen ersetzt das Kürzel beim Überfahren und bei Auswahl -->
                                    <div class="conv-list-item__lead" @click.stop>
                                        <v-checkbox-btn
                                            :model-value="selection.has(conv.phone_number)"
                                            density="compact"
                                            class="conv-list-item__check"
                                            @update:model-value="toggleConversation(conv, $event)"
                                        />
                                        <v-avatar size="36" class="conv-list-item__avatar wa-page__avatar" :style="{ background: avatarColor(conv.phone_number) }">
                                            {{ initials(conv.customer_name || conv.contact_name || conv.phone_number) }}
                                        </v-avatar>
                                    </div>
                                </template>
                                <v-list-item-title class="text-body-2">
                                    {{ conv.customer_name || conv.contact_name || conv.phone_number }}
                                </v-list-item-title>
                                <v-list-item-subtitle class="text-caption">
                                    <span v-if="conv.last_direction === 'O'">{{ t('WhatsAppView.you') }}: </span>
                                    {{ truncate(conv.last_message, 40) }}
                                </v-list-item-subtitle>
                                <template #append>
                                    <!-- Schnellaktion beim Überfahren: ein Klick, ohne den Chat zu öffnen -->
                                    <v-btn
                                        v-if="conv.last_inbound_time"
                                        class="conv-list-item__quick"
                                        :icon="conv.unread_count > 0 ? 'mdi-email-open-outline' : 'mdi-email-outline'"
                                        size="small"
                                        variant="text"
                                        :title="conv.unread_count > 0 ? t('WhatsAppView.markRead') : t('WhatsAppView.markUnread')"
                                        @click.stop="setConversationsRead([conv.phone_number], conv.unread_count > 0)"
                                    />
                                    <div class="text-right">
                                        <div class="text-caption wa-page__muted">{{ formatDate(conv.last_message_time) }}</div>
                                        <v-badge
                                            v-if="conv.unread_count > 0"
                                            :content="conv.unread_count"
                                            color="primary"
                                            inline
                                        />
                                    </div>
                                </template>
                            </v-list-item>
                        </v-list>
                    </section-card>
                </v-col>

                <!-- Rechte Spalte: Chat -->
                <v-col v-if="selectedConv" cols="12" md="8">
                    <section-card plain>
                        <!-- Chat-Kopf: Kürzel, Name (führt zum Kunden) und Rufnummer -->
                        <template #title>
                            <span
                                class="wa-page__chat-head"
                                :class="{ 'wa-page__chat-head--link': selectedConv.customer_id }"
                                @click="selectedConv.customer_id && openCustomer(selectedConv)"
                            >
                                <v-avatar size="32" class="wa-page__avatar" :style="{ background: avatarColor(selectedConv.phone_number) }">
                                    {{ initials(selectedConv.customer_name || selectedConv.contact_name || selectedConv.phone_number) }}
                                </v-avatar>
                                <span class="wa-page__chat-name">{{ selectedConv.customer_name || selectedConv.contact_name || selectedConv.phone_number }}</span>
                                <span class="wa-page__chat-phone">{{ selectedConv.phone_number }}</span>
                            </span>
                        </template>
                        <template #actions>
                            <v-btn
                                v-if="hasInboundMessage"
                                icon="mdi-email-outline"
                                size="small"
                                variant="text"
                                :title="t('WhatsAppView.markUnread')"
                                :loading="markingUnread"
                                @click="setConversationsRead([selectedConv.phone_number], false)"
                            />
                            <v-btn icon="mdi-close" size="small" variant="text" @click="selectedConv = null; chatMessages = []" />
                        </template>

                        <!-- Chat Messages -->
                        <div v-if="loadingChat" class="wa-page__empty">
                            <v-progress-circular indeterminate />
                        </div>

                        <div v-else ref="chatContainer" class="chat-container">
                            <div v-if="!chatMessages.length" class="wa-page__empty">
                                <v-icon size="44" class="mb-2">mdi-chat-outline</v-icon>
                                <div>{{ t('WhatsAppView.noMessages') }}</div>
                            </div>
                            <template v-else>
                                <template v-for="(msg, idx) in chatMessages" :key="msg.id">
                                    <!-- Datumstrenner -->
                                    <div v-if="showDateSeparator(idx)" class="chat-date-separator">
                                        <span class="chat-date-chip">{{ formatDateLabel(msg.itime) }}</span>
                                    </div>

                                    <div
                                        class="chat-row"
                                        :class="[msg.direction === 'O' ? 'chat-row--out' : 'chat-row--in', { 'chat-row--reacted': msg.reaction }]"
                                    >
                                        <div class="chat-bubble chat-msg-card" :class="msg.direction === 'O' ? 'chat-bubble--out' : 'chat-bubble--in'" style="position: relative;">
                                            <!-- Löschen-Button (per Hover sichtbar) -->
                                            <v-btn
                                                class="chat-msg-delete"
                                                icon
                                                size="x-small"
                                                variant="text"
                                                :title="t('WhatsAppView.deleteMessage')"
                                                @click.stop="confirmDeleteMessage(msg)"
                                            >
                                                <v-icon size="14" color="grey">mdi-delete-outline</v-icon>
                                            </v-btn>
                                            <!-- Kontaktname bei eingehend -->
                                            <div v-if="msg.direction === 'I' && msg.contact_name" class="chat-bubble__sender">
                                                {{ msg.contact_name }}
                                            </div>

                                            <!-- Dokument -->
                                            <div v-if="msg.message_type === 'document'" class="chat-document" :class="{ 'chat-document--clickable': msg.media_url }" @click="downloadDocument(msg)">
                                                <div class="chat-document__icon">
                                                    <v-icon size="28" color="red-darken-1">mdi-file-pdf-box</v-icon>
                                                </div>
                                                <div class="chat-document__info">
                                                    <div class="chat-document__name">{{ msg.message_text || 'Dokument' }}</div>
                                                    <div class="chat-document__type">PDF</div>
                                                </div>
                                                <v-btn v-if="msg.media_url && selectedConv?.customer_id" icon size="x-small" variant="text" :title="t('WhatsAppView.saveToFolder')" :loading="savingMedia[msg.id]" @click.stop="saveMediaToFolder(msg)">
                                                    <v-icon size="18" color="primary">mdi-folder-download</v-icon>
                                                </v-btn>
                                                <v-btn v-if="canScanMedia(msg)" icon size="x-small" variant="text" :title="t('WhatsAppView.scanFahrzeugschein')" :loading="scanningMedia[msg.id]" @click.stop="scanMedia(msg)">
                                                    <v-icon size="18" color="primary">mdi-card-search-outline</v-icon>
                                                </v-btn>
                                                <v-icon v-if="msg.media_url" size="20" color="grey" class="ms-auto">mdi-download</v-icon>
                                                <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="18" width="2" class="ms-auto" />
                                            </div>
                                            <div v-if="msg.message_type === 'document' && msg.media_caption" class="text-body-2 mt-1" style="white-space: pre-wrap;">{{ msg.media_caption }}</div>

                                            <!-- Bild -->
                                            <div v-else-if="msg.message_type === 'image'" class="chat-image">
                                                <template v-if="mediaCache[msg.id]">
                                                    <div class="chat-image__wrapper">
                                                        <img
                                                            :src="mediaCache[msg.id]"
                                                            class="chat-image__img"
                                                            @click="openImageViewer(mediaCache[msg.id], msg.media_caption)"
                                                        />
                                                        <div class="chat-image__actions" :class="{ 'chat-image__actions--busy': scanningMedia[msg.id] }">
                                                            <v-btn
                                                                v-if="canScanMedia(msg)"
                                                                class="chat-image__action"
                                                                size="x-small"
                                                                variant="tonal"
                                                                icon
                                                                :loading="scanningMedia[msg.id]"
                                                                :title="t('WhatsAppView.scanFahrzeugschein')"
                                                                @click.stop="scanMedia(msg)"
                                                            >
                                                                <v-icon size="16">mdi-card-search-outline</v-icon>
                                                            </v-btn>
                                                            <v-btn
                                                                v-if="selectedConv?.customer_id"
                                                                class="chat-image__action"
                                                                size="x-small"
                                                                variant="tonal"
                                                                icon
                                                                :loading="savingMedia[msg.id]"
                                                                :title="t('WhatsAppView.saveToFolder')"
                                                                @click.stop="saveMediaToFolder(msg)"
                                                            >
                                                                <v-icon size="16">mdi-folder-download</v-icon>
                                                            </v-btn>
                                                            <v-btn
                                                                class="chat-image__action"
                                                                size="x-small"
                                                                variant="tonal"
                                                                icon
                                                                @click.stop="downloadMedia(msg)"
                                                            >
                                                                <v-icon size="16">mdi-download</v-icon>
                                                            </v-btn>
                                                        </div>
                                                    </div>
                                                </template>
                                                <div v-else-if="msg.media_url" class="chat-image__placeholder">
                                                    <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="28" width="2" color="grey" />
                                                    <v-icon v-else size="40" color="grey-lighten-1">mdi-image-broken-variant</v-icon>
                                                </div>
                                                <div v-else class="chat-image__placeholder">
                                                    <v-icon size="40" color="grey">mdi-image</v-icon>
                                                </div>
                                                <div v-if="msg.media_caption" class="chat-image__caption">{{ msg.media_caption }}</div>
                                            </div>

                                            <!-- Audio / Sprachnachricht -->
                                            <div v-else-if="msg.message_type === 'audio' || msg.message_type === 'voice'" class="chat-audio">
                                                <audio v-if="mediaCache[msg.id]" :src="mediaCache[msg.id]" controls preload="none" style="max-width: 260px; height: 36px;" />
                                                <template v-else>
                                                    <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="20" width="2" class="mr-1" />
                                                    <v-icon v-else size="20" class="mr-1">mdi-microphone</v-icon>
                                                    <span class="text-caption">{{ t('WhatsAppView.voiceMessage') }}</span>
                                                </template>
                                            </div>

                                            <!-- Video -->
                                            <div v-else-if="msg.message_type === 'video'" class="chat-image">
                                                <template v-if="mediaCache[msg.id]">
                                                    <div class="chat-image__wrapper">
                                                        <video
                                                            :src="mediaCache[msg.id]"
                                                            controls
                                                            preload="metadata"
                                                            style="max-width: 260px; max-height: 260px; border-radius: 6px; display: block;"
                                                        />
                                                        <v-btn
                                                            class="chat-image__download"
                                                            size="x-small"
                                                            variant="tonal"
                                                            icon
                                                            @click.stop="downloadMedia(msg)"
                                                        >
                                                            <v-icon size="16">mdi-download</v-icon>
                                                        </v-btn>
                                                        <v-btn
                                                            v-if="selectedConv?.customer_id"
                                                            class="chat-image__save"
                                                            size="x-small"
                                                            variant="tonal"
                                                            icon
                                                            :loading="savingMedia[msg.id]"
                                                            :title="t('WhatsAppView.saveToFolder')"
                                                            @click.stop="saveMediaToFolder(msg)"
                                                        >
                                                            <v-icon size="16">mdi-folder-download</v-icon>
                                                        </v-btn>
                                                    </div>
                                                </template>
                                                <div v-else-if="msg.media_url" class="chat-image__placeholder">
                                                    <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="28" width="2" color="grey" />
                                                    <v-icon v-else size="40" color="grey-lighten-1">mdi-video-outline</v-icon>
                                                </div>
                                                <div v-if="msg.media_caption" class="chat-image__caption">{{ msg.media_caption }}</div>
                                            </div>

                                            <!-- Sticker -->
                                            <div v-else-if="msg.message_type === 'sticker'" class="chat-image">
                                                <template v-if="mediaCache[msg.id]">
                                                    <img :src="mediaCache[msg.id]" style="max-width: 150px; max-height: 150px;" />
                                                </template>
                                                <div v-else-if="msg.media_url" class="d-flex align-center">
                                                    <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="20" width="2" class="mr-1" />
                                                    <v-icon v-else size="20" class="mr-1">mdi-sticker-emoji</v-icon>
                                                    <span class="text-caption">Sticker</span>
                                                </div>
                                            </div>

                                            <!-- Standort -->
                                            <div v-else-if="msg.message_type === 'location'" class="chat-location">
                                                <div style="width: 260px; border-radius: 6px; overflow: hidden; border: 1px solid rgba(0,0,0,0.1);">
                                                    <iframe :src="buildMapEmbedUrl(msg.message_text)" style="width: 260px; height: 160px; border: none; display: block; pointer-events: none;" loading="lazy"></iframe>
                                                    <a :href="'https://maps.google.com/?q=' + parseLocationCoords(msg.message_text)" target="_blank" rel="noopener" class="d-flex align-center pa-2 text-decoration-none" style="background: rgba(0,0,0,0.03);">
                                                        <v-icon size="18" color="red" class="mr-1">mdi-map-marker</v-icon>
                                                        <span class="text-caption text-medium-emphasis flex-grow-1">{{ parseLocationCoords(msg.message_text) }}</span>
                                                        <v-icon size="14" color="grey">mdi-open-in-new</v-icon>
                                                    </a>
                                                </div>
                                            </div>

                                            <!-- Kontakt -->
                                            <div v-else-if="msg.message_type === 'contacts'" class="chat-contacts">
                                                <template v-if="parseContacts(msg.message_text).length">
                                                    <div
                                                        v-for="(contact, ci) in parseContacts(msg.message_text)"
                                                        :key="ci"
                                                        class="chat-contact-card"
                                                    >
                                                        <div class="d-flex align-center mb-1">
                                                            <v-icon size="20" color="green-darken-2" class="mr-2">mdi-account-circle</v-icon>
                                                            <span class="font-weight-medium text-body-2">{{ contact.name }}</span>
                                                        </div>
                                                        <div v-if="contact.org" class="text-caption text-medium-emphasis ms-7">{{ contact.org }}</div>
                                                        <div v-for="(phone, pi) in contact.phones" :key="'p'+pi" class="d-flex align-center ms-7 mt-1">
                                                            <v-icon size="14" class="mr-1" color="grey">mdi-phone</v-icon>
                                                            <span class="text-caption">{{ phone }}</span>
                                                        </div>
                                                        <div v-for="(email, ei) in contact.emails" :key="'e'+ei" class="d-flex align-center ms-7 mt-1">
                                                            <v-icon size="14" class="mr-1" color="grey">mdi-email-outline</v-icon>
                                                            <span class="text-caption">{{ email }}</span>
                                                        </div>
                                                        <div class="d-flex ga-2 mt-2">
                                                            <v-btn size="x-small" variant="tonal" color="primary" prepend-icon="mdi-account-plus" @click="createFromContact(contact, 'C')">
                                                                {{ t('WhatsAppView.createCustomer') }}
                                                            </v-btn>
                                                            <v-btn size="x-small" variant="tonal" color="secondary" prepend-icon="mdi-account-plus" @click="createFromContact(contact, 'V')">
                                                                {{ t('WhatsAppView.createVendor') }}
                                                            </v-btn>
                                                        </div>
                                                    </div>
                                                </template>
                                                <div v-else class="d-flex align-center">
                                                    <v-icon size="20" color="green-darken-2" class="mr-1">mdi-account-circle</v-icon>
                                                    <span class="text-body-2">{{ msg.message_text || '[Kontakt]' }}</span>
                                                </div>
                                            </div>

                                            <!-- Text (Standard) -->
                                            <div v-else class="chat-bubble__text">
                                                <div v-html="linkifyText(msg.message_text)"></div>
                                                <!-- Dokument-Anhang bei Template-Nachrichten -->
                                                <div v-if="msg.media_url && msg.media_mime_type === 'application/pdf'" class="chat-document mt-2" :class="{ 'chat-document--clickable': msg.media_url }" @click="downloadDocument(msg)">
                                                    <div class="chat-document__icon">
                                                        <v-icon size="28" color="red-darken-1">mdi-file-pdf-box</v-icon>
                                                    </div>
                                                    <div class="chat-document__info">
                                                        <div class="chat-document__name">PDF</div>
                                                    </div>
                                                    <v-btn v-if="selectedConv?.customer_id" icon size="x-small" variant="text" :title="t('WhatsAppView.saveToFolder')" :loading="savingMedia[msg.id]" @click.stop="saveMediaToFolder(msg)">
                                                        <v-icon size="18" color="primary">mdi-folder-download</v-icon>
                                                    </v-btn>
                                                    <v-btn v-if="canScanMedia(msg)" icon size="x-small" variant="text" :title="t('WhatsAppView.scanFahrzeugschein')" :loading="scanningMedia[msg.id]" @click.stop="scanMedia(msg)">
                                                        <v-icon size="18" color="primary">mdi-card-search-outline</v-icon>
                                                    </v-btn>
                                                    <v-icon size="20" color="grey" class="ms-auto">mdi-download</v-icon>
                                                    <v-progress-circular v-if="mediaLoading[msg.id]" indeterminate size="18" width="2" class="ms-auto" />
                                                </div>
                                            </div>

                                            <!-- Zeitstempel + Status + Weiterleiten -->
                                            <div class="chat-bubble__meta">
                                                <v-btn
                                                    v-if="canForwardWhatsApp(msg)"
                                                    class="chat-bubble__forward"
                                                    icon="mdi-share"
                                                    size="x-small"
                                                    variant="text"
                                                    density="compact"
                                                    :title="t('WhatsAppView.forward')"
                                                    @click.stop="openForwardDialog(msg)"
                                                />
                                                <span>{{ formatTime(msg.itime) }}</span>
                                                <v-icon
                                                    v-if="msg.direction === 'O'"
                                                    size="14"
                                                    class="chat-bubble__status"
                                                    :class="{
                                                        'text-blue': msg.status === 'read',
                                                        'text-red': msg.status === 'failed',
                                                        'text-grey': msg.status !== 'read' && msg.status !== 'failed'
                                                    }"
                                                >
                                                    {{ statusIcon(msg.status) }}
                                                </v-icon>
                                            </div>

                                            <!-- Fehlermeldung -->
                                            <div v-if="msg.status === 'failed' && msg.error_message" class="chat-bubble__error">
                                                <v-icon size="12" color="red" class="mr-1">mdi-alert-circle</v-icon>
                                                {{ msg.error_message }}
                                            </div>

                                            <!-- Reaktion des Kunden auf diese Nachricht -->
                                            <div v-if="msg.reaction" class="chat-reaction" :title="t('WhatsAppView.reaction')">{{ msg.reaction }}</div>
                                        </div>
                                    </div>
                                </template>
                            </template>
                        </div>

                        <!-- Anhang-Vorschau -->
                        <div v-if="attachedFile" class="wa-page__attachment">
                            <v-chip
                                color="primary"
                                variant="tonal"
                                closable
                                prepend-icon="mdi-paperclip"
                                @click:close="attachedFile = null"
                            >
                                {{ attachedFile.name }}
                            </v-chip>
                        </div>

                        <!-- Nachricht senden -->
                        <div class="wa-page__composer">
                            <div class="d-flex align-end ga-1">
                                <v-menu location="top start">
                                    <template #activator="{ props }">
                                        <v-btn
                                            v-bind="props"
                                            icon="mdi-paperclip"
                                            variant="text"
                                        />
                                    </template>
                                    <v-list density="compact">
                                        <v-list-item
                                            prepend-icon="mdi-upload"
                                            :title="t('WhatsAppView.attachFile')"
                                            @click="triggerFileUpload"
                                        />
                                        <v-list-item
                                            v-if="selectedConv?.customer_id"
                                            prepend-icon="mdi-folder-open"
                                            :title="t('WhatsAppView.attachFromDocs')"
                                            @click="openDocumentPicker"
                                        />
                                    </v-list>
                                </v-menu>
                                <input
                                    ref="fileInputRef"
                                    type="file"
                                    style="display: none"
                                    accept=".pdf,.jpg,.jpeg,.png,.gif,.webp,.mp4,.mp3,.ogg"
                                    @change="onFileSelected"
                                />
                                <!-- Emoji-Picker -->
                                <v-menu v-model="showEmojiPicker" :close-on-content-click="false" location="top start">
                                    <template #activator="{ props: emojiProps }">
                                        <v-btn
                                            v-bind="emojiProps"
                                            icon="mdi-emoticon-happy-outline"
                                            variant="text"
                                        />
                                    </template>
                                    <EmojiPicker
                                        :native="true"
                                        :disable-skin-tones="true"
                                        :display-recent="true"
                                        theme="light"
                                        @select="onEmojiSelect"
                                    />
                                </v-menu>
                                <v-textarea
                                    v-model="replyMessage"
                                    :placeholder="t('WhatsAppView.message')"
                                    rows="1"
                                    max-rows="6"
                                    auto-grow
                                    hide-details
                                    bg-color="surface"
                                    class="mx-1"
                                    @keydown.enter.exact.prevent="doSendReply"
                                />
                                <!-- Sendezeit: leer = sofort, nachts mit dem nächsten Morgen vorbelegt -->
                                <send-time-field v-model="replySendAt" compact class="mr-1" :disabled="sending" />
                                <v-btn
                                    color="primary"
                                    :loading="sending"
                                    :disabled="!replyMessage.trim() && !attachedFile"
                                    :title="replySendAt ? t('Scheduled.sendLater') : t('WhatsAppView.send')"
                                    @click="doSendReply"
                                    :icon="replySendAt ? 'mdi-send-clock-outline' : 'mdi-send'"
                                    variant="flat"
                                />
                            </div>
                        </div>

                        <!-- Kundendokumente-Dialog -->
                        <v-dialog v-model="showDocPicker" max-width="500">
                            <section-card class="wa-theme" :title="t('WhatsAppView.customerDocs')" icon="mdi-folder-open-outline" plain>
                                <template #actions>
                                    <v-btn icon="mdi-close" size="small" variant="text" @click="showDocPicker = false" />
                                </template>
                                    <v-list v-if="customerFiles.length" density="compact" class="wa-page__doclist">
                                        <v-list-item
                                            v-for="file in customerFiles"
                                            :key="file.path"
                                            :prepend-icon="file.basename.endsWith('.pdf') ? 'mdi-file-pdf-box' : 'mdi-file-image'"
                                            :title="file.basename"
                                            @click="selectCustomerFile(file)"
                                        />
                                    </v-list>
                                    <div v-else-if="docPickerLoading" class="wa-page__empty">
                                        <v-progress-circular indeterminate />
                                    </div>
                                    <div v-else class="wa-page__empty">
                                        {{ t('WhatsAppView.noDocuments') }}
                                    </div>
                            </section-card>
                        </v-dialog>
                    </section-card>
                </v-col>

                <!-- Kein Chat ausgewählt -->
                <v-col v-else cols="12" md="8">
                    <section-card plain>
                        <div class="wa-page__placeholder">
                            <v-icon size="72" class="mb-3">mdi-whatsapp</v-icon>
                            <div>{{ t('WhatsAppView.title') }}</div>
                        </div>
                    </section-card>
                </v-col>
            </v-row>
        </template>

        <!-- Bild-Betrachter Dialog -->
        <v-dialog v-model="showImageViewer" max-width="900">
            <section-card class="wa-theme" :title="t('WhatsAppView.image')" icon="mdi-image-outline" plain>
                <template #actions>
                    <v-btn icon="mdi-download" size="small" variant="text" :title="t('WhatsAppView.download')" @click="downloadViewerImage" />
                    <v-btn icon="mdi-close" size="small" variant="text" @click="showImageViewer = false" />
                </template>
                <div class="wa-page__viewer">
                    <img :src="viewerImageSrc" />
                </div>
                <div v-if="viewerCaption" class="wa-page__viewer-caption">{{ viewerCaption }}</div>
            </section-card>
        </v-dialog>

        <!-- Speichern-Dialog -->
        <v-dialog v-model="showSaveDialog" max-width="500">
            <section-card class="wa-theme" :title="t('WhatsAppView.saveToFolder')" icon="mdi-folder-download-outline">
                <template #actions>
                    <v-btn icon="mdi-close" size="small" variant="text" @click="showSaveDialog = false" />
                </template>
                    <!-- Speicherort -->
                    <div class="text-caption font-weight-medium mb-1">{{ t('WhatsAppView.saveLocation') }}</div>
                    <div class="wa-page__save-path">
                        <v-icon size="small" class="mr-1">mdi-folder-open-outline</v-icon>
                        <span class="text-body-2">/{{ saveCurrentPath || t('WhatsAppView.rootFolder') }}</span>
                    </div>

                    <!-- Ordner-Navigation (optional in Unterordner wechseln) -->
                    <div v-if="saveFolders.length || saveCurrentPath" class="text-caption font-weight-medium mb-1">{{ t('WhatsAppView.changeFolder') }}</div>
                    <v-card v-if="saveFolders.length || saveCurrentPath" variant="outlined" class="wa-page__save-folders">
                        <v-list density="compact" class="pa-0">
                            <v-list-item
                                v-if="saveCurrentPath"
                                @click="navigateSaveFolder('..')"
                                prepend-icon="mdi-arrow-up"
                                title=".."
                                class="text-medium-emphasis"
                            />
                            <v-list-item
                                v-for="folder in saveFolders"
                                :key="folder"
                                @click="navigateSaveFolder(folder)"
                                prepend-icon="mdi-folder"
                                :title="folder"
                            />
                        </v-list>
                        <div v-if="saveFolderLoading" class="d-flex justify-center pa-3">
                            <v-progress-circular indeterminate size="24" width="2" />
                        </div>
                    </v-card>

                    <!-- Dateiname -->
                    <v-text-field
                        v-model="saveFilename"
                        :label="t('WhatsAppView.saveFilename')"
                    />
                <div class="wa-page__dialog-actions">
                    <v-btn variant="text" @click="showSaveDialog = false">{{ t('WhatsAppView.cancel') }}</v-btn>
                    <v-btn color="primary" prepend-icon="mdi-content-save-outline" :loading="savingToFolder" :disabled="!saveFilename.trim()" @click="doSaveToFolder">
                        {{ t('WhatsAppView.saveBtn') }}
                    </v-btn>
                </div>
            </section-card>
        </v-dialog>

        <!-- Compose Dialog -->
        <v-dialog v-model="showCompose" max-width="500" persistent>
            <section-card class="wa-theme" :title="t('WhatsAppView.compose')" icon="mdi-message-plus-outline">
                <template #actions>
                    <v-btn icon="mdi-close" size="small" variant="text" @click="showCompose = false" />
                </template>
                    <!-- Kundensuche -->
                    <v-autocomplete
                        v-model="composeCustomer"
                        v-model:search="customerSearch"
                        :items="customerResults"
                        :loading="customerLoading"
                        :placeholder="t('WhatsAppView.searchCustomer')"
                        :label="t('WhatsAppView.customer')"
                        class="mb-3"
                        item-value="id"
                        item-title="name"
                        return-object
                        no-filter
                        clearable
                        hide-no-data
                        prepend-inner-icon="mdi-account-search"
                        @update:search="onCustomerSearch"
                        @update:model-value="onCustomerSelect"
                    >
                        <template #item="{ item, props: itemProps }">
                            <v-list-item v-bind="itemProps">
                                <template #subtitle>
                                    <span>{{ item.number }}</span>
                                    <span class="ml-2">{{ item.phones.join(', ') }}</span>
                                </template>
                            </v-list-item>
                        </template>
                    </v-autocomplete>

                    <!-- Telefonnummer-Auswahl -->
                    <v-select
                        v-if="composePhones.length > 1"
                        v-model="composeData.to"
                        :items="composePhones"
                        :label="t('WhatsAppView.selectPhone')"
                        class="mb-3"
                    />
                    <v-text-field
                        v-else
                        v-model="composeData.to"
                        :label="t('WhatsAppView.to')"
                        class="mb-3"
                        prepend-inner-icon="mdi-phone"
                    />

                    <v-textarea
                        v-model="composeData.message"
                        :label="t('WhatsAppView.message')"
                        rows="5"
                        auto-grow
                        @keydown.enter.exact.prevent="doSendCompose"
                    />
                <div class="wa-page__dialog-actions">
                    <v-btn variant="text" @click="showCompose = false">
                        {{ t('WhatsAppView.cancel') }}
                    </v-btn>
                    <send-time-field v-model="composeSendAt" :disabled="composeSending" />
                    <v-btn color="primary" size="large" :prepend-icon="composeSendAt ? 'mdi-send-clock-outline' : 'mdi-send'" :loading="composeSending" :disabled="!composeData.to || !composeData.message.trim()" @click="doSendCompose">
                        {{ composeSendAt ? t('Scheduled.sendLater') : t('WhatsAppView.send') }}
                    </v-btn>
                </div>
            </section-card>
        </v-dialog>

        <!-- Weiterleiten-Dialog -->
        <WhatsappForwardDialog v-model="showForwardDialog" :message="forwardMessage" @forwarded="onForwarded" />

        <!-- Löschen-Bestätigungsdialog -->
        <v-dialog v-model="showDeleteConfirm" max-width="400">
            <section-card class="wa-theme" :title="t('WhatsAppView.deleteMessage')" icon="mdi-delete-outline">
                <template #actions>
                    <v-btn icon="mdi-close" size="small" variant="text" @click="showDeleteConfirm = false" />
                </template>
                <div>{{ t('WhatsAppView.deleteConfirm') }}</div>
                <div class="wa-page__dialog-actions">
                    <v-btn variant="text" @click="showDeleteConfirm = false">{{ t('WhatsAppView.cancel') }}</v-btn>
                    <v-btn color="error" variant="flat" :loading="deleting" @click="doDeleteMessage">{{ t('WhatsAppView.deleteMessage') }}</v-btn>
                </div>
            </section-card>
        </v-dialog>
    </v-container>
</template>

<script>
import { ref, reactive, computed, onMounted, onUnmounted, nextTick, watch } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { useRouter, useRoute } from 'vue-router'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toast from '@/core/utils/toasts.js'
import { waMediaCache } from '@/core/utils/whatsappMediaCache.js'
import { pickMobilePhone } from '@/core/utils/phoneFormat.js'
import { useWhatsAppScan } from '@/core/composables/useWhatsAppScan.js'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import PageHeader from '@/core/components/layout/page-header.vue'
import SectionCard from '@/core/components/layout/section-card.vue'
import WhatsappForwardDialog, { canForwardWhatsApp } from '@/core/components/whatsapp-forward.dialog.vue'
import SendTimeField from '@/core/components/scheduled/send-time.field.vue'
import ScheduledButton from '@/core/components/scheduled/scheduled.button.vue'
import { scheduleMessage, nightDefaultSendAt } from '@/core/composables/useScheduled.js'
import EmojiPicker from 'vue3-emoji-picker'
import 'vue3-emoji-picker/css'

// Gemeinsamer Cache fuer beide WhatsApp-Views (Standalone + Kunden-Tab)
const mediaCache = waMediaCache

export default {
    name: 'WhatsAppView',
    components: { NavbarView, PageHeader, SectionCard, EmojiPicker, WhatsappForwardDialog, SendTimeField, ScheduledButton },

    setup() {
        const { t } = useI18n()
        const router = useRouter()
        const route = useRoute()
        const oserp = oserpStore()

        const conversations = ref([])
        const loading = ref(false)
        const configError = ref(false)
        const searchText = ref('')
        let searchDebounceTimer = null
        watch(searchText, () => {
            if (searchDebounceTimer) clearTimeout(searchDebounceTimer)
            searchDebounceTimer = setTimeout(loadConversations, 300)
        })

        const selectedConv = ref(null)
        const chatMessages = ref([])
        const loadingChat = ref(false)
        const replyMessage = ref('')
        const sending = ref(false)
        const chatContainer = ref(null)
        const attachedFile = ref(null) // { name, base64, mimeType }
        const fileInputRef = ref(null)
        const showDocPicker = ref(false)
        const customerFiles = ref([])
        const docPickerLoading = ref(false)

        const showEmojiPicker = ref(false)

        // Fahrzeugscheinscanner (nur mit LxCars)
        const { scanningMedia, canScanMedia, scanMedia } = useWhatsAppScan()

        // Als ungelesen markieren
        const markingUnread = ref(false)
        const hasInboundMessage = computed(() => chatMessages.value.some(m => m.direction === 'I'))

        // Auswahl in der Übersicht (Telefonnummern) für die Sammelaktionen
        const selection = reactive(new Set())

        function toggleConversation(conv, on) {
            if (on) selection.add(conv.phone_number)
            else selection.delete(conv.phone_number)
        }

        function toggleAllConversations(on) {
            selection.clear()
            if (on) conversations.value.forEach(c => selection.add(c.phone_number))
        }

        // Konversationen als gelesen (read = true) oder ungelesen markieren
        async function setConversationsRead(phone_numbers, read) {
            if (!phone_numbers.length || markingUnread.value) return
            markingUnread.value = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: read ? 'markWhatsAppRead' : 'markWhatsAppUnread',
                    phone_numbers
                })
                if (resp.data.success) {
                    // Offenen Chat schließen — er würde beim nächsten Laden wieder als gelesen markiert
                    if (!read && selectedConv.value && phone_numbers.includes(selectedConv.value.phone_number)) {
                        selectedConv.value = null
                        chatMessages.value = []
                    }
                    selection.clear()
                    await loadConversations()
                } else {
                    toast.error(t('WhatsAppView.markUnreadError'))
                }
            } catch {
                toast.error(t('WhatsAppView.markUnreadError'))
            } finally {
                markingUnread.value = false
            }
        }

        // Nachricht löschen
        const showDeleteConfirm = ref(false)
        const deleting = ref(false)
        const deleteTarget = ref(null)

        function confirmDeleteMessage(msg) {
            deleteTarget.value = msg
            showDeleteConfirm.value = true
        }

        async function doDeleteMessage() {
            if (!deleteTarget.value) return
            deleting.value = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'deleteWhatsAppMessage',
                    message_id: deleteTarget.value.id
                })
                if (resp.data.success) {
                    chatMessages.value = chatMessages.value.filter(m => m.id !== deleteTarget.value.id)
                    toast.success(t('WhatsAppView.deleteSuccess'))
                } else {
                    toast.error(resp.data.text || t('WhatsAppView.deleteError'))
                }
            } catch {
                toast.error(t('WhatsAppView.deleteError'))
            } finally {
                deleting.value = false
                showDeleteConfirm.value = false
                deleteTarget.value = null
            }
        }

        const showForwardDialog = ref(false)
        const forwardMessage = ref(null)

        const showCompose = ref(false)
        const composeData = ref({ to: '', message: '' })
        const composeSending = ref(false)
        const composePhones = ref([])
        const composeCustomer = ref(null)
        const customerSearch = ref('')
        const customerResults = ref([])
        const customerLoading = ref(false)
        let customerSearchTimeout = null
        let eventSource = null

        // Loading-Status (lokal pro Instanz), Cache ist global
        const mediaLoading = reactive({})

        // Speichern-Dialog
        const showSaveDialog = ref(false)
        const saveCurrentPath = ref('')
        const saveFolders = ref([])
        const saveFilename = ref('')
        const saveFolderLoading = ref(false)
        const savingToFolder = ref(false)
        const savingMedia = reactive({}) // Loading-Indikator auf Buttons
        let saveMediaMsg = null // Nachricht die gespeichert werden soll

        // Bild-Betrachter
        const showImageViewer = ref(false)
        const viewerImageSrc = ref('')
        const viewerCaption = ref('')

        // Config prüfen
        function checkConfig() {
            const token = oserp.getClientDefaultValue('whatsapp_access_token', '')
            const phoneId = oserp.getClientDefaultValue('whatsapp_phone_number_id', '')
            configError.value = !(token && phoneId)
            return !configError.value
        }

        async function loadConversations() {
            loading.value = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppConversations',
                    search: searchText.value,
                    limit: 100
                })
                if (resp.data.success) {
                    conversations.value = resp.data.payload?.conversations || []
                    // Auswahl auf die noch sichtbaren Konversationen beschränken
                    const visible = new Set(conversations.value.map(c => c.phone_number))
                    selection.forEach(phone_number => { if (!visible.has(phone_number)) selection.delete(phone_number) })
                }
            } catch {
                // WhatsApp nicht verfügbar
            } finally {
                loading.value = false
            }
        }

        async function selectConversation(conv) {
            selectedConv.value = conv
            loadingChat.value = true
            chatMessages.value = []
            replyMessage.value = ''

            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppChat',
                    phone_number: conv.phone_number,
                    limit: 200
                })
                if (resp.data.success) {
                    chatMessages.value = resp.data.payload?.messages || []
                }

                // Ungelesene Nachrichten als gelesen markieren
                if (conv.unread_count > 0) {
                    axios.post('/api/whatsapp/', {
                        action: 'markWhatsAppRead',
                        phone_number: conv.phone_number
                    })
                    conv.unread_count = 0
                }
            } catch {
                // Fehler beim Laden
            } finally {
                loadingChat.value = false
                await nextTick()
                scrollToBottom()
                loadAllMedia()
            }
        }

        // Sendezeit (Später senden): leer = sofort; nachts mit dem nächsten Morgen vorbelegt
        const replySendAt = ref(nightDefaultSendAt())
        const composeSendAt = ref('')
        watch(showCompose, (open) => { if (open) composeSendAt.value = nightDefaultSendAt() })

        /** Später senden: Antwort im offenen Chat (Text oder Datei) zum gewählten Zeitpunkt */
        async function doScheduleReply(text, file) {
            sending.value = true
            try {
                const common = { to: selectedConv.value.phone_number, message: text, customer_id: selectedConv.value.customer_id || 0 }
                const planned = file
                    ? await scheduleMessage('whatsapp_file', replySendAt.value, { ...common, document_base64: file.base64, filename: file.name,
                        customer_name: selectedConv.value.customer_name || selectedConv.value.contact_name || '' })
                    : await scheduleMessage('whatsapp', replySendAt.value, { ...common,
                        customer_name: selectedConv.value.customer_name || selectedConv.value.contact_name || '' })
                if (!planned.ok) {
                    toast.error(planned.error)
                    return
                }
                replyMessage.value = ''
                attachedFile.value = null
                replySendAt.value = nightDefaultSendAt()
            } finally {
                sending.value = false
            }
        }

        async function doSendReply() {
            const text = replyMessage.value.trim()
            const file = attachedFile.value
            if ((!text && !file) || !selectedConv.value) return
            if (replySendAt.value) return doScheduleReply(text, file)

            sending.value = true
            try {
                let success = false

                // Dokument senden (mit oder ohne Text)
                if (file) {
                    const resp = await axios.post('/api/whatsapp/', {
                        action: 'sendWhatsAppChatDocument',
                        to: selectedConv.value.phone_number,
                        message: text,
                        customer_id: selectedConv.value.customer_id || 0,
                        document_base64: file.base64,
                        filename: file.name
                    })
                    success = resp.data.success
                    if (!success) {
                        const detail = resp.data.text || ''
                        toast.error(detail || t('WhatsAppView.sendError'))
                    }
                    // Nach loadChat() wird das Medium per loadAllMedia() geladen und im globalen Cache gespeichert
                } else {
                    // Nur Text
                    const resp = await axios.post('/api/whatsapp/', {
                        action: 'sendWhatsAppMessage',
                        to: selectedConv.value.phone_number,
                        message: text,
                        customer_id: selectedConv.value.customer_id || 0,
                        customer_name: selectedConv.value.customer_name || selectedConv.value.contact_name || ''
                    })
                    success = resp.data.success
                    if (!success) toast.error(t('WhatsAppView.sendError'))
                }

                if (success) {
                    replyMessage.value = ''
                    attachedFile.value = null
                    toast.success(t('WhatsAppView.sendSuccess'))
                    await selectConversation(selectedConv.value)
                }
            } catch (err) {
                console.error('WhatsApp doSendReply error:', err)
                toast.error(t('WhatsAppView.sendError'))
            } finally {
                sending.value = false
            }
        }

        // ===== Dateianhang =====

        function triggerFileUpload() {
            fileInputRef.value?.click()
        }

        function onFileSelected(event) {
            const file = event.target.files?.[0]
            if (!file) return
            const reader = new FileReader()
            reader.onload = () => {
                attachedFile.value = {
                    name: file.name,
                    base64: reader.result.split(',')[1],
                    mimeType: file.type
                }
            }
            reader.readAsDataURL(file)
            event.target.value = ''
        }

        async function openDocumentPicker() {
            if (!selectedConv.value?.customer_id) return
            showDocPicker.value = true
            docPickerLoading.value = true
            try {
                const resp = await axios.post('/api/customer_vendor/', {
                    action: 'vfIndex',
                    cv_id: selectedConv.value.customer_id,
                    src: 'C'
                })
                if (resp.data.success) {
                    const entries = resp.data.payload?.files || resp.data.payload || []
                    customerFiles.value = entries.filter(f => f.type === 'file')
                } else {
                    customerFiles.value = []
                }
            } catch {
                customerFiles.value = []
            } finally {
                docPickerLoading.value = false
            }
        }

        async function selectCustomerFile(file) {
            showDocPicker.value = false
            try {
                const resp = await axios.post('/api/customer_vendor/', {
                    action: 'vfDownload',
                    cv_id: selectedConv.value.customer_id,
                    src: 'C',
                    path: file.path
                }, { responseType: 'arraybuffer' })
                const base64 = btoa(new Uint8Array(resp.data).reduce((data, byte) => data + String.fromCharCode(byte), ''))
                attachedFile.value = {
                    name: file.basename,
                    base64: base64,
                    mimeType: file.basename.endsWith('.pdf') ? 'application/pdf' : 'image/jpeg'
                }
            } catch {
                toast.error(t('WhatsAppView.downloadError'))
            }
        }

        async function doSendCompose() {
            const to = composeData.value.to.trim()
            const message = composeData.value.message.trim()
            if (!to || !message) return

            composeSending.value = true
            try {
                // Später senden: planen statt senden
                if (composeSendAt.value) {
                    const planned = await scheduleMessage('whatsapp', composeSendAt.value, {
                        to, message, customer_id: composeCustomer.value?.id || 0, customer_name: composeCustomer.value?.name || ''
                    })
                    if (!planned.ok) {
                        toast.error(planned.error)
                        return
                    }
                    showCompose.value = false
                    composeData.value = { to: '', message: '' }
                    composeCustomer.value = null
                    composePhones.value = []
                    return
                }
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'sendWhatsAppMessage',
                    to: to,
                    message: message,
                    customer_id: composeCustomer.value?.id || 0,
                    customer_name: composeCustomer.value?.name || ''
                })
                if (resp.data.success) {
                    showCompose.value = false
                    composeData.value = { to: '', message: '' }
                    composeCustomer.value = null
                    composePhones.value = []
                    toast.success(t('WhatsAppView.sendSuccess'))
                    await loadConversations()
                } else {
                    toast.error(t('WhatsAppView.sendError'))
                }
            } catch (err) {
                console.error('WhatsApp doSendCompose error:', err)
                toast.error(t('WhatsAppView.sendError'))
            } finally {
                composeSending.value = false
            }
        }

        function onCustomerSearch(val) {
            if (customerSearchTimeout) clearTimeout(customerSearchTimeout)
            if (!val || val.length < 2) {
                customerResults.value = []
                return
            }
            customerLoading.value = true
            customerSearchTimeout = setTimeout(async () => {
                try {
                    const resp = await axios.post('/api/whatsapp/', {
                        action: 'searchCvPhones',
                        query: val
                    })
                    if (resp.data.success) {
                        customerResults.value = resp.data.payload || []
                    }
                } catch {
                    customerResults.value = []
                } finally {
                    customerLoading.value = false
                }
            }, 300)
        }

        function onCustomerSelect(item) {
            if (!item) {
                composePhones.value = []
                return
            }
            composePhones.value = item.phones || []
            // Bei mehreren Nummern die Handynummer vorauswählen
            if (composePhones.value.length) {
                composeData.value.to = pickMobilePhone(composePhones.value)
            }
        }

        function openCustomer(conv) {
            if (conv.customer_id) {
                const routeName = conv.src === 'V' ? 'change-vendor' : 'change-customer'
                router.push({ name: routeName, params: { id: conv.customer_id }, query: { tab: 'whatsapp' } })
            }
        }

        function scrollToBottom() {
            const doScroll = () => {
                if (chatContainer.value) {
                    chatContainer.value.scrollTop = chatContainer.value.scrollHeight
                }
            }
            doScroll()
            // Nochmal nach kurzem Delay (Bilder/Medien koennen Hoehe aendern)
            setTimeout(doScroll, 150)
            setTimeout(doScroll, 500)
        }

        // Alle Bilder im Chat laden
        function loadAllMedia() {
            chatMessages.value
                .filter(msg => ['image', 'audio', 'voice', 'video', 'sticker'].includes(msg.message_type) && msg.media_url && !mediaCache[msg.id])
                .forEach(msg => loadMedia(msg))
        }

        async function loadMedia(msg) {
            const msgId = msg.id
            if (!msg.media_url || mediaCache[msgId] || mediaLoading[msgId]) return

            mediaLoading[msgId] = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppMedia',
                    media_id: msg.media_url
                })
                if (resp.data.success && resp.data.payload?.data) {
                    const mimeType = resp.data.payload.mime_type || 'image/jpeg'
                    mediaCache[msgId] = `data:${mimeType};base64,${resp.data.payload.data}`
                }
            } catch {
                // Fehler beim Laden des Mediums
            } finally {
                delete mediaLoading[msgId]
            }
        }

        function openImageViewer(src, caption) {
            viewerImageSrc.value = src
            viewerCaption.value = caption || ''
            showImageViewer.value = true
        }

        async function downloadDocument(msg) {
            const msgId = msg.id
            if (!msg.media_url) return
            if (mediaLoading[msgId]) return

            // Bereits im Cache?
            if (mediaCache[msgId]) {
                triggerDownload(mediaCache[msgId], msg.message_text || 'Dokument.pdf')
                return
            }

            mediaLoading[msgId] = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppMedia',
                    media_id: msg.media_url
                })
                if (resp.data.success && resp.data.payload?.data) {
                    const mimeType = resp.data.payload.mime_type || 'application/pdf'
                    const dataUrl = `data:${mimeType};base64,${resp.data.payload.data}`
                    mediaCache[msgId] = dataUrl
                    triggerDownload(dataUrl, msg.message_text || 'Dokument.pdf')
                } else {
                    toast.error(t('WhatsAppView.downloadError'))
                }
            } catch {
                toast.error(t('WhatsAppView.downloadError'))
            } finally {
                delete mediaLoading[msgId]
            }
        }

        function triggerDownload(dataUrl, filename) {
            const link = document.createElement('a')
            link.href = dataUrl
            link.download = filename
            document.body.appendChild(link)
            link.click()
            document.body.removeChild(link)
        }

        function downloadMedia(msg) {
            const dataUrl = mediaCache[msg.id]
            if (!dataUrl) return

            const link = document.createElement('a')
            link.href = dataUrl
            const ext = (msg.media_mime_type || 'image/jpeg').split('/').pop() || 'jpg'
            link.download = msg.media_caption || `whatsapp_${msg.id}.${ext}`
            document.body.appendChild(link)
            link.click()
            document.body.removeChild(link)
        }

        function downloadViewerImage() {
            if (!viewerImageSrc.value) return
            const link = document.createElement('a')
            link.href = viewerImageSrc.value
            link.download = viewerCaption.value || 'whatsapp_image.jpg'
            document.body.appendChild(link)
            link.click()
            document.body.removeChild(link)
        }

        function deriveSaveFilename(msg) {
            // 1. Lokaler Pfad? Dateiname extrahieren (z.B. "customers/123/whatsapp/2024-01-01_image.jpg")
            const mediaUrl = msg.media_url || ''
            if (mediaUrl.includes('/')) {
                const basename = mediaUrl.split('/').pop()
                if (basename && basename.includes('.')) return basename
            }
            // 2. message_text nur nutzen wenn es wie ein Dateiname aussieht (hat Extension, kein [ ])
            const text = msg.message_text || ''
            if (text && text.includes('.') && !text.startsWith('[')) return text
            // 3. Caption verwenden wenn vorhanden
            const caption = msg.media_caption || ''
            if (caption && caption.includes('.')) return caption
            // 4. Fallback: aus Typ + Media-ID generieren
            const extMap = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf', 'audio/ogg': 'ogg', 'video/mp4': 'mp4' }
            const ext = extMap[msg.media_mime_type] || (msg.media_mime_type || '').split('/').pop() || 'bin'
            const id = mediaUrl.replace(/[^a-zA-Z0-9]/g, '').slice(-10) || Date.now()
            return `whatsapp_${id}.${ext}`
        }

        async function saveMediaToFolder(msg) {
            if (!msg.media_url || !selectedConv.value?.customer_id) return
            saveMediaMsg = msg
            saveCurrentPath.value = ''
            saveFilename.value = deriveSaveFilename(msg)
            showSaveDialog.value = true
            loadSaveFolders('')
        }

        async function loadSaveFolders(path) {
            saveFolderLoading.value = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'getWhatsAppMediaSaveFolders',
                    customer_id: selectedConv.value.customer_id,
                    path
                })
                if (resp.data.success) {
                    saveFolders.value = resp.data.payload?.folders || []
                    saveCurrentPath.value = resp.data.payload?.path || ''
                }
            } catch {
                saveFolders.value = []
            } finally {
                saveFolderLoading.value = false
            }
        }

        function navigateSaveFolder(folder) {
            if (folder === '..') {
                const parts = saveCurrentPath.value.split('/').filter(Boolean)
                parts.pop()
                loadSaveFolders(parts.join('/'))
            } else {
                const newPath = saveCurrentPath.value ? saveCurrentPath.value + '/' + folder : folder
                loadSaveFolders(newPath)
            }
        }

        async function doSaveToFolder() {
            if (!saveMediaMsg || !saveFilename.value.trim()) return
            savingToFolder.value = true
            try {
                const resp = await axios.post('/api/whatsapp/', {
                    action: 'saveWhatsAppMediaToFolder',
                    media_id: saveMediaMsg.media_url,
                    customer_id: selectedConv.value.customer_id,
                    filename: saveFilename.value.trim(),
                    path: saveCurrentPath.value
                })
                if (resp.data.success) {
                    toast.success(t('WhatsAppView.saveToFolderSuccess', { filename: resp.data.payload?.filename || saveFilename.value }))
                    showSaveDialog.value = false
                } else {
                    toast.error(resp.data.text || t('WhatsAppView.saveToFolderError'))
                }
            } catch {
                toast.error(t('WhatsAppView.saveToFolderError'))
            } finally {
                savingToFolder.value = false
            }
        }

        function parseContacts(text) {
            try { return JSON.parse(text) } catch { return [] }
        }

        function createFromContact(contact, src) {
            const query = {}
            if (contact.name) query.prefill_name = contact.name
            if (contact.phones?.length) query.prefill_phone = contact.phones[0]
            if (contact.emails?.length) query.prefill_email = contact.emails[0]
            router.push({ name: src === 'V' ? 'vendor-new' : 'customer-new', query })
        }

        // Emoji einfuegen
        function onEmojiSelect(emoji) {
            replyMessage.value += emoji.i
            showEmojiPicker.value = false
        }

        // Weiterleiten (Dialog: whatsapp-forward.dialog.vue)
        function openForwardDialog(msg) {
            forwardMessage.value = msg
            showForwardDialog.value = true
        }

        // Nach dem Weiterleiten: Chatliste auffrischen, der Empfänger rückt nach oben
        function onForwarded() {
            forwardMessage.value = null
            loadConversations()
        }

        function parseLocationCoords(text) {
            if (!text) return '0,0'
            const match = text.match(/([-\d.]+),\s*([-\d.]+)/)
            return match ? match[1] + ',' + match[2] : '0,0'
        }

        function buildMapEmbedUrl(text) {
            const coords = parseLocationCoords(text)
            const [lat, lon] = coords.split(',').map(Number)
            const d = 0.004
            return `https://www.openstreetmap.org/export/embed.html?bbox=${lon-d},${lat-d},${lon+d},${lat+d}&layer=mapnik&marker=${lat},${lon}`
        }

        function linkifyText(text) {
            if (!text) return ''
            const escaped = text
                .replace(/&/g, '&amp;')
                .replace(/</g, '&lt;')
                .replace(/>/g, '&gt;')
            return escaped.replace(
                /(https?:\/\/[^\s<]+)/g,
                '<a href="$1" target="_blank" rel="noopener noreferrer" style="color: #1565c0; text-decoration: underline; word-break: break-all;">$1</a>'
            )
        }

        function formatDate(dateStr) {
            if (!dateStr) return ''
            try {
                const d = new Date(dateStr)
                if (isNaN(d.getTime())) return dateStr
                const now = new Date()
                if (d.toDateString() === now.toDateString()) {
                    return d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
                }
                return d.toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit' })
            } catch {
                return dateStr
            }
        }

        function formatDateTime(isoStr) {
            if (!isoStr) return ''
            const d = new Date(isoStr)
            return d.toLocaleString('de-DE', {
                day: '2-digit', month: '2-digit',
                hour: '2-digit', minute: '2-digit'
            })
        }

        function formatTime(isoStr) {
            if (!isoStr) return ''
            const d = new Date(isoStr)
            return d.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit' })
        }

        function formatDateLabel(isoStr) {
            if (!isoStr) return ''
            const d = new Date(isoStr)
            const now = new Date()
            const yesterday = new Date(now)
            yesterday.setDate(yesterday.getDate() - 1)

            if (d.toDateString() === now.toDateString()) return t('WhatsAppView.today')
            if (d.toDateString() === yesterday.toDateString()) return t('WhatsAppView.yesterday')
            return d.toLocaleDateString('de-DE', { day: '2-digit', month: '2-digit', year: 'numeric' })
        }

        function showDateSeparator(idx) {
            if (idx === 0) return true
            const prev = new Date(chatMessages.value[idx - 1].itime)
            const curr = new Date(chatMessages.value[idx].itime)
            return prev.toDateString() !== curr.toDateString()
        }

        function statusIcon(status) {
            switch (status) {
                case 'sent': return 'mdi-check'
                case 'delivered': return 'mdi-check-all'
                case 'read': return 'mdi-check-all'
                case 'failed': return 'mdi-alert-circle'
                default: return 'mdi-clock-outline'
            }
        }

        function truncate(str, len) {
            if (!str) return ''
            return str.length > len ? str.substring(0, len) + '...' : str
        }

        // Kürzelfarbe je Gesprächspartner, gleiche Berechnung wie in der E-Mail-Liste
        function avatarColor(key) {
            let hash = 0
            for (const ch of String(key || '')) hash = (hash * 31 + ch.charCodeAt(0)) % 360
            return `hsl(${hash} 45% 45%)`
        }

        function initials(name) {
            if (!name) return '?'
            const parts = name.trim().split(/\s+/)
            if (parts.length >= 2) {
                return (parts[0][0] + parts[parts.length - 1][0]).toUpperCase()
            }
            return name.substring(0, 2).toUpperCase()
        }

        // Telefonnummer normalisieren (nur Ziffern, fuer den Vergleich mit gespeicherten Nummern)
        function normalizePhoneDigits(phone) {
            return (phone || '').replace(/\D/g, '')
        }

        onMounted(async () => {
            if (checkConfig()) {
                await loadConversations()

                // Auto-Select per Query-Parameter (z.B. aus phone-action-bar oder Anrufliste)
                const phoneFromQuery = route.query.phone
                if (phoneFromQuery) {
                    const wanted = normalizePhoneDigits(phoneFromQuery)
                    const match = conversations.value.find(c => normalizePhoneDigits(c.phone_number) === wanted)
                    if (match) {
                        selectConversation(match)
                    } else {
                        // Keine bestehende Konversation -> Compose-Dialog mit vorbelegter Nummer
                        composeData.value = { to: phoneFromQuery, message: '' }
                        showCompose.value = true
                    }
                } else if (conversations.value.length && !selectedConv.value && !(conversations.value[0].unread_count > 0)) {
                    // Default: neueste Konversation auswählen — außer sie ist ungelesen,
                    // sonst ginge die Ungelesen-Marke schon beim Aufruf der Seite verloren
                    selectConversation(conversations.value[0])
                }

                // SSE fuer Echtzeit-Updates bei eingehenden Nachrichten
                eventSource = new EventSource('/sse/events')
                eventSource.onmessage = (event) => {
                    try {
                        const data = JSON.parse(event.data)
                        if (data.message_type === undefined) return // Kein WhatsApp-Event
                    } catch {
                        return
                    }
                    // Konversationsliste aktualisieren
                    loadConversations()
                    // Aktiven Chat aktualisieren, falls offen
                    if (selectedConv.value) {
                        selectConversation(selectedConv.value)
                    }
                }
                eventSource.onerror = () => { /* SSE-Fehler still ignorieren */ }
            }
        })

        onUnmounted(() => {
            if (eventSource) {
                eventSource.close()
                eventSource = null
            }
        })

        return {
            t,
            conversations, loading, configError, searchText,
            selectedConv, chatMessages, loadingChat,
            replyMessage, sending, chatContainer,
            showCompose, composeData, composeSending, composePhones,
            composeCustomer, customerSearch, customerResults, customerLoading,
            attachedFile, fileInputRef, showDocPicker, customerFiles, docPickerLoading,
            triggerFileUpload, onFileSelected, openDocumentPicker, selectCustomerFile,
            mediaCache, mediaLoading, savingMedia,
            showSaveDialog, saveCurrentPath, saveFolders, saveFilename, saveFolderLoading, savingToFolder,
            showImageViewer, viewerImageSrc, viewerCaption,
            showEmojiPicker, onEmojiSelect,
            scanningMedia, canScanMedia, scanMedia,
            markingUnread, hasInboundMessage, setConversationsRead,
            selection, toggleConversation, toggleAllConversations,
            showDeleteConfirm, deleting, confirmDeleteMessage, doDeleteMessage,
            showForwardDialog, forwardMessage,
            openForwardDialog, onForwarded, canForwardWhatsApp,
            loadConversations, selectConversation,
            doSendReply, doSendCompose, replySendAt, composeSendAt,
            onCustomerSearch, onCustomerSelect,
            openCustomer,
            openImageViewer, downloadDocument, downloadMedia, downloadViewerImage,
            saveMediaToFolder, navigateSaveFolder, doSaveToFolder,
            formatDate, formatDateTime, formatTime, formatDateLabel,
            showDateSeparator, statusIcon, truncate, initials, avatarColor,
            linkifyText, parseLocationCoords, buildMapEmbedUrl, parseContacts, createFromContact
        }
    }
}
</script>

<style scoped>
/* WhatsApp-Grün als feste Markenfarbe dieser Ansicht – unabhängig vom
   gewählten Farbschema (bei Graphit oder Blau wäre sonst alles grau).
   Vuetify setzt --v-theme-primary an jedem Baustein mit Theme-Klasse neu,
   deshalb gilt die Überschreibung auch für die Theme-Klassen darunter. */
.wa-theme,
.wa-theme :deep(.v-theme--light),
.wa-theme :deep(.v-theme--dark) {
    --wa-green: #008069;
    --v-theme-primary: 0, 128, 105;
    --v-theme-on-primary: 255, 255, 255;
    --oserp-primary: var(--wa-green);
    --oserp-on-primary: #ffffff;
    --oserp-primary-strong: color-mix(in srgb, var(--wa-green) 82%, #000);
    --oserp-primary-soft: color-mix(in srgb, var(--wa-green) 14%, rgb(var(--v-theme-surface)));
    --oserp-primary-faint: color-mix(in srgb, var(--wa-green) 6%, rgb(var(--v-theme-surface)));
    --oserp-section-head-bg: color-mix(in srgb, var(--wa-green) 9%, rgb(var(--v-theme-surface)));
    --oserp-surface-soft: color-mix(in srgb, var(--wa-green) 5%, rgb(var(--v-theme-surface)));
}

.wa-page {
    padding: var(--oserp-page-pad);
}

/* Kürzel wie in der E-Mail-Liste: weiße Schrift auf der Farbe des Gesprächspartners */
.wa-page__avatar {
    color: #fff;
    font-size: 0.8125rem;
    font-weight: 600;
}

.wa-page__logo {
    color: #25d366;
    margin-inline-end: var(--oserp-gap-xs);
    vertical-align: -0.1em;
}

.wa-page__search {
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.wa-page__list {
    max-height: calc(100vh - 330px);
    overflow-y: auto;
}

.wa-page__muted {
    color: var(--oserp-text-muted);
}

.wa-page__empty,
.wa-page__placeholder {
    text-align: center;
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.wa-page__placeholder {
    min-height: 420px;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
}

/* Chat-Kopf: Kürzel, Name, Rufnummer in einer Zeile */
.wa-page__chat-head {
    display: inline-flex;
    align-items: center;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs) var(--oserp-gap-sm);
}

.wa-page__chat-head--link {
    cursor: pointer;
}

.wa-page__chat-head--link:hover .wa-page__chat-name {
    color: var(--oserp-primary);
    text-decoration: underline;
}

.wa-page__chat-phone {
    font-size: 0.8125rem;
    font-weight: 400;
    color: var(--oserp-text-muted);
}

.wa-page__attachment {
    padding: var(--oserp-gap-sm) var(--oserp-gap) 0;
    background: var(--oserp-surface-soft);
    border-top: 1px solid var(--oserp-border-soft);
}

.wa-page__composer {
    padding: var(--oserp-gap-sm);
    background: var(--oserp-surface-soft);
    border-top: 1px solid var(--oserp-border-soft);
}

.wa-page__attachment + .wa-page__composer {
    border-top: none;
}

.wa-page__dialog-actions {
    display: flex;
    justify-content: flex-end;
    gap: var(--oserp-gap-sm);
    margin-top: var(--oserp-gap-lg);
}

.wa-page__doclist {
    max-height: 60vh;
    overflow-y: auto;
}

.wa-page__viewer {
    text-align: center;
    background: #1a1a1a;
    line-height: 0;
}

.wa-page__viewer img {
    max-width: 100%;
    max-height: 80vh;
    object-fit: contain;
}

.wa-page__viewer-caption {
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    font-size: 0.875rem;
    border-top: 1px solid var(--oserp-border-soft);
}

.wa-page__save-path {
    display: flex;
    align-items: center;
    margin-bottom: var(--oserp-gap);
    padding: var(--oserp-gap-sm);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
    font-size: 0.875rem;
}

.wa-page__save-folders {
    max-height: 200px;
    overflow-y: auto;
    margin-bottom: var(--oserp-gap);
    border-color: var(--oserp-border);
}

.conv-list-item {
    border-bottom: 1px solid var(--oserp-border-soft);
    border-left: 3px solid transparent;
}

/* Ungelesen: Randmarke und fette Schrift, wie in der E-Mail-Liste */
.conv-list-item--unread {
    border-left-color: var(--oserp-primary);
}

.conv-list-item--unread :deep(.v-list-item-title),
.conv-list-item--unread :deep(.v-list-item-subtitle) {
    font-weight: 700;
}

.conv-list-item--checked {
    background: var(--oserp-primary-soft);
}

.conv-list-item__lead {
    position: relative;
    width: 36px;
    height: 36px;
    margin-inline-end: var(--oserp-gap);
}

/* Auswahlkästchen ersetzt das Kürzel beim Überfahren und bei Auswahl */
.conv-list-item__check {
    position: absolute;
    inset: 0;
    display: none;
    justify-content: center;
}

.conv-list-item:hover .conv-list-item__check,
.conv-list-item--checked .conv-list-item__check {
    display: flex;
}

.conv-list-item:hover .conv-list-item__avatar,
.conv-list-item--checked .conv-list-item__avatar {
    visibility: hidden;
}

.conv-list-item__quick {
    display: none;
}

.conv-list-item:hover .conv-list-item__quick {
    display: inline-flex;
}

.conv-selbar {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-xs) var(--oserp-gap-sm);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.conv-selbar__count {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

/* ============================================
   CHAT CONTAINER - WhatsApp-style
   ============================================ */
.chat-container {
    height: max(320px, calc(100vh - 400px));
    overflow-y: auto;
    background-color: #efeae2;
    background-image: url("data:image/svg+xml,%3Csvg width='60' height='60' viewBox='0 0 60 60' xmlns='http://www.w3.org/2000/svg'%3E%3Cg fill='none' fill-rule='evenodd'%3E%3Cg fill='%23d4cfc6' fill-opacity='0.25'%3E%3Cpath d='M36 34v-4h-2v4h-4v2h4v4h2v-4h4v-2h-4zm0-30V0h-2v4h-4v2h4v4h2V6h4V4h-4zM6 34v-4H4v4H0v2h4v4h2v-4h4v-2H6zM6 4V0H4v4H0v2h4v4h2V6h4V4H6z'/%3E%3C/g%3E%3C/g%3E%3C/svg%3E");
    padding: 16px 12px;
}

/* Datumstrenner */
.chat-date-separator {
    text-align: center;
    margin: 12px 0;
}

.chat-date-chip {
    display: inline-block;
    background: rgba(225, 218, 208, 0.9);
    color: #54656f;
    font-size: 12px;
    font-weight: 500;
    padding: 4px 12px;
    border-radius: 8px;
    box-shadow: 0 1px 1px rgba(0, 0, 0, 0.08);
}

/* Chat-Zeile */
.chat-row {
    display: flex;
    margin-bottom: 3px;
}

.chat-row--out {
    justify-content: flex-end;
}

.chat-row--in {
    justify-content: flex-start;
}

/* Reaktion: Marke am unteren Rand der Blase, die Zeile braucht dafür Platz */
.chat-row--reacted {
    margin-bottom: 18px;
}
.chat-reaction {
    position: absolute;
    bottom: -14px;
    left: 8px;
    padding: 0 6px;
    font-size: 14px;
    line-height: 22px;
    background: #fff;
    border: 1px solid rgba(0, 0, 0, 0.08);
    border-radius: 12px;
    box-shadow: 0 1px 1px rgba(0, 0, 0, 0.1);
    cursor: default;
    z-index: 1;
}
.chat-bubble--out .chat-reaction {
    left: auto;
    right: 8px;
}

/* Chat-Bubble */
.chat-bubble {
    max-width: 65%;
    min-width: 100px;
    padding: 6px 8px 4px;
    border-radius: 8px;
    position: relative;
    box-shadow: 0 1px 1px rgba(0, 0, 0, 0.1);
    word-wrap: break-word;
}

.chat-bubble--out {
    background-color: #d9fdd3;
    border-top-right-radius: 0;
}

.chat-bubble--in {
    background-color: #ffffff;
    border-top-left-radius: 0;
}

.chat-bubble__sender {
    font-size: 12px;
    font-weight: 600;
    color: #1fa855;
    margin-bottom: 2px;
}

.chat-bubble__text {
    font-size: 14px;
    line-height: 1.4;
    color: #111b21;
    white-space: pre-wrap;
}

/* Zeitstempel + Status */
.chat-bubble__meta {
    display: flex;
    align-items: center;
    justify-content: flex-end;
    gap: 3px;
    margin-top: 2px;
    font-size: 11px;
    color: #667781;
    line-height: 1;
}

.chat-bubble__status {
    margin-left: 1px;
}

/* Fehlermeldung */
.chat-bubble__error {
    display: flex;
    align-items: center;
    font-size: 11px;
    color: #d32f2f;
    margin-top: 4px;
    padding-top: 4px;
    border-top: 1px solid rgba(211, 47, 47, 0.2);
}

/* Dokument-Darstellung */
.chat-document {
    display: flex;
    align-items: center;
    background: rgba(0, 0, 0, 0.04);
    border-radius: 6px;
    padding: 8px 10px;
    margin-bottom: 2px;
    gap: 10px;
}

.chat-document__icon {
    flex-shrink: 0;
}

.chat-document__info {
    overflow: hidden;
}

.chat-document__name {
    font-size: 13px;
    font-weight: 500;
    color: #111b21;
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
}

.chat-document__type {
    font-size: 11px;
    color: #667781;
    text-transform: uppercase;
}

.chat-document--clickable {
    cursor: pointer;
    transition: background 0.15s;
}

.chat-document--clickable:hover {
    background: rgba(0, 0, 0, 0.08);
}

/* Bild-Darstellung */
.chat-image {
    margin-bottom: 2px;
}

.chat-image__wrapper {
    position: relative;
    display: inline-block;
}

.chat-image__img {
    max-width: 280px;
    max-height: 280px;
    border-radius: 6px;
    cursor: pointer;
    display: block;
    object-fit: cover;
}

.chat-image__img:hover {
    opacity: 0.92;
}

.chat-image__download {
    position: absolute;
    top: 6px;
    right: 6px;
    opacity: 0;
    transition: opacity 0.15s;
    background: rgba(255, 255, 255, 0.85) !important;
}

.chat-image__wrapper:hover .chat-image__download,
.chat-image__wrapper:hover .chat-image__save,
.chat-image__wrapper:hover .chat-image__actions,
.chat-image__actions--busy {
    opacity: 1;
}

/* Bild: Aktionsleiste oben rechts (Scanner, Ordner, Download) */
.chat-image__actions {
    position: absolute;
    top: 6px;
    right: 6px;
    display: flex;
    gap: 4px;
    opacity: 0;
    transition: opacity 0.15s;
}

.chat-image__action {
    background: rgba(255, 255, 255, 0.85) !important;
}

.chat-image__save {
    position: absolute;
    top: 6px;
    right: 36px;
    opacity: 0;
    transition: opacity 0.15s;
    background: rgba(255, 255, 255, 0.85) !important;
}

.chat-image__placeholder {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 200px;
    height: 140px;
    background: rgba(0, 0, 0, 0.04);
    border-radius: 6px;
}

.chat-image__caption {
    font-size: 13px;
    color: #111b21;
    margin-top: 4px;
}

/* Audio/Video/Sticker */
.chat-audio {
    display: flex;
    align-items: center;
    padding: 4px 0;
    color: #667781;
}

/* Weiterleiten-Button: immer sichtbar (auf Touch-Geräten gibt es kein Hover) */
.chat-bubble__forward {
    opacity: 0.45;
    transition: opacity 0.15s;
    margin-right: 4px;
}
.chat-bubble:hover .chat-bubble__forward {
    opacity: 0.75;
}
.chat-bubble__forward:hover {
    opacity: 1 !important;
}

/* Kontakt-Karte */
.chat-contact-card {
    background: rgba(0,0,0,0.04);
    border-radius: 8px;
    padding: 8px 10px;
    margin: 2px 0;
}
.chat-contact-card + .chat-contact-card { margin-top: 6px; }
.chat-contact-card a { color: #1565c0; }
.chat-msg-card { padding-right: 28px !important; }
.chat-msg-card .chat-msg-delete { position: absolute; top: 2px; right: 2px; opacity: 0; transition: opacity 0.15s; z-index: 1; }
.chat-msg-card:hover .chat-msg-delete { opacity: 1; }
</style>
