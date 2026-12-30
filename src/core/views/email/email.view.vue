<!-- src/core/views/email/email.view.vue -->
<!--
    E-Mail-Client: Ordner | Nachrichtenliste | Lesebereich.

    Bedienung wie in einem Mailprogramm, nur schneller:
    - Jede Aktion (löschen, verschieben, Spam, Archiv) wirkt sofort und lässt
      sich über „Rückgängig“ zurücknehmen — keine Rückfragen.
    - Tastenkürzel (Taste ? zeigt sie), Mehrfachauswahl, Ziehen in Ordner.
    - Lernender Spamfilter: „Spam“ und „Kein Spam“ sind die Lehrmeister; was der
      Filter selbst verschoben hat, steht mit Begründung an der Nachricht.
    - Bilder fremder Server (Zählpixel) bleiben gesperrt, bis man sie freigibt.
-->
<template>
    <NavbarView />
    <v-container class="mail-page" fluid>
        <v-alert v-if="configError && accounts.length < 2" type="warning" variant="tonal" density="compact">
            {{ t('EmailView.noConfig') }}
        </v-alert>

        <div v-else ref="layout" class="mail" :class="'mail--' + pane" :style="{ height: layoutHeight }">
            <!-- ==================== Ordner ==================== -->
            <aside class="mail__folders">
                <v-btn color="primary" variant="flat" block prepend-icon="mdi-pencil" @click="compose()">
                    {{ t('EmailView.compose.new') }}
                </v-btn>
                <!-- Später senden: eigene geplante Nachrichten -->
                <scheduled-button block />

                <!-- Postfächer: das eigene und die weiteren E-Mail-Adressen der Firma -->
                <nav v-if="accounts.length > 1" class="mail__taglist mail__taglist--accounts">
                    <div class="mail__taghead mail__taghead--plain">
                        <span>{{ t('EmailView.accounts.title') }}</span>
                    </div>
                    <button
                        v-for="account in accounts"
                        :key="account.id"
                        type="button"
                        class="mail-folder"
                        :class="{ 'mail-folder--active': account.id === currentAccount }"
                        :title="account.address"
                        @click="selectAccount(account.id)"
                    >
                        <v-icon size="small">{{ ACCOUNT_ICONS[account.kind] || ACCOUNT_ICONS.extra }}</v-icon>
                        <span class="mail-folder__name">{{ accountLabel(account) }}</span>
                        <span v-if="accountUnseen(account)" class="mail-folder__count">{{ accountUnseen(account) }}</span>
                    </button>
                </nav>

                <nav class="mail__folderlist">
                    <!-- Bei mehreren Postfächern: Überschrift, damit klar ist, dass die Ordner zum gewählten Postfach gehören -->
                    <div v-if="accounts.length > 1" class="mail__taghead mail__taghead--plain">
                        <span>{{ t('EmailView.folders') }}</span>
                    </div>
                    <button
                        v-for="folder in sortedFolders"
                        :key="folder.name"
                        type="button"
                        class="mail-folder"
                        :class="{
                            'mail-folder--active': folder.name === currentFolder,
                            'mail-folder--drop': dropFolder === folder.name,
                            'mail-folder--sub': !folder.role,
                        }"
                        :disabled="folder.noSelect"
                        @click="selectFolder(folder.name)"
                        @dragover.prevent="dropFolder = folder.name"
                        @dragleave="dropFolder = ''"
                        @drop.prevent="onDropFolder(folder, $event)"
                    >
                        <v-icon size="small">{{ folderIcon(folder) }}</v-icon>
                        <span class="mail-folder__name">{{ folderLabel(folder) }}</span>
                        <span v-if="folder.unseen" class="mail-folder__count">{{ folder.unseen }}</span>
                    </button>
                </nav>

                <!-- Schlagwörter: Klick filtert, Nachrichten lassen sich daraufziehen -->
                <nav class="mail__taglist">
                    <div class="mail__taghead">
                        <span>{{ t('EmailView.tags.title') }}</span>
                        <v-btn icon="mdi-cog-outline" size="x-small" variant="text" :title="t('EmailView.tags.manage')" @click="showTags = true" />
                    </div>
                    <button
                        v-for="tag in tags"
                        :key="tag.key"
                        type="button"
                        class="mail-folder"
                        :class="{ 'mail-folder--active': tagFilter === tag.key, 'mail-folder--drop': dropFolder === 'tag:' + tag.key }"
                        @click="setTagFilter(tagFilter === tag.key ? '' : tag.key)"
                        @dragover.prevent="dropFolder = 'tag:' + tag.key"
                        @dragleave="dropFolder = ''"
                        @drop.prevent="onDropTag(tag, $event)"
                    >
                        <v-icon size="small" :color="tag.color">mdi-tag</v-icon>
                        <span class="mail-folder__name">{{ tagLabel(tag) }}</span>
                    </button>
                </nav>

                <button type="button" class="mail-folder mail-folder--tool" @click="showSpam = true">
                    <v-icon size="small" :color="spamBusy ? 'primary' : undefined">mdi-shield-check-outline</v-icon>
                    <span class="mail-folder__name">{{ t('EmailView.spam.title') }}</span>
                    <v-progress-circular v-if="spamBusy" indeterminate size="14" width="2" color="primary" />
                </button>
                <button type="button" class="mail-folder mail-folder--tool" @click="openRules()">
                    <v-icon size="small">mdi-filter-cog-outline</v-icon>
                    <span class="mail-folder__name">{{ t('EmailView.rules.title') }}</span>
                </button>
                <button type="button" class="mail-folder mail-folder--tool" @click="showHelp = true">
                    <v-icon size="small">mdi-keyboard-outline</v-icon>
                    <span class="mail-folder__name">{{ t('EmailView.shortcuts.title') }}</span>
                </button>
            </aside>

            <!-- ==================== Liste ==================== -->
            <section class="mail__list">
                <div class="mail__toolbar">
                    <v-btn v-if="mobile" icon="mdi-menu" size="small" variant="text" :title="t('EmailView.folders')" @click="pane = 'folders'" />
                    <v-text-field
                        ref="searchField"
                        v-model="searchText"
                        :placeholder="t('EmailView.search')"
                        variant="solo-filled"
                        density="compact"
                        flat
                        hide-details
                        single-line
                        clearable
                        prepend-inner-icon="mdi-magnify"
                        @keyup.enter="reload()"
                        @click:clear="searchText = ''; reload()"
                    >
                        <template #append-inner>
                            <v-btn
                                icon="mdi-text-search"
                                size="x-small"
                                variant="text"
                                :color="searchBody ? 'primary' : undefined"
                                :title="t('EmailView.searchBody')"
                                @click.stop="searchBody = !searchBody; if (searchText) reload()"
                            />
                        </template>
                    </v-text-field>
                    <v-btn icon="mdi-refresh" size="small" variant="text" :loading="loading" :title="t('EmailView.refresh')" @click="refresh()" />
                </div>

                <!-- Filter bzw. Sammelaktionen bei Auswahl -->
                <div class="mail__filterbar">
                    <template v-if="selection.size">
                        <v-checkbox-btn
                            :model-value="selection.size === emails.length"
                            :indeterminate="selection.size < emails.length"
                            density="compact"
                            @update:model-value="toggleAll"
                        />
                        <span class="mail__selcount">{{ t('EmailView.selected', { count: selection.size }) }}</span>
                        <v-spacer />
                        <v-btn icon="mdi-email-open-outline" size="small" variant="text" :title="t('EmailView.markRead')" @click="act('seen')" />
                        <v-btn icon="mdi-email-outline" size="small" variant="text" :title="t('EmailView.markUnread')" @click="act('unseen')" />
                        <v-btn icon="mdi-tag-outline" size="small" variant="text" :title="t('EmailView.tags.title')" @click="openTagMenu($event, null)" />
                        <v-btn icon="mdi-archive-arrow-down-outline" size="small" variant="text" :title="t('EmailView.archive')" @click="act('archive')" />
                        <v-btn
                            :icon="inJunk ? 'mdi-shield-check-outline' : 'mdi-alert-octagon-outline'"
                            size="small"
                            variant="text"
                            :title="inJunk ? t('EmailView.notSpam') : t('EmailView.markSpam')"
                            @click="act(inJunk ? 'ham' : 'spam')"
                        />
                        <v-btn icon="mdi-delete-outline" size="small" variant="text" :title="t('EmailView.delete')" @click="act('trash')" />
                        <v-btn icon="mdi-close" size="small" variant="text" :title="t('EmailView.clearSelection')" @click="selection.clear()" />
                    </template>
                    <template v-else>
                        <v-chip-group v-model="filter" mandatory selected-class="text-primary" @update:model-value="reload()">
                            <v-chip value="" size="small" variant="tonal">{{ t('EmailView.filter.all') }}</v-chip>
                            <v-chip value="unseen" size="small" variant="tonal">{{ t('EmailView.filter.unseen') }}</v-chip>
                            <v-chip value="flagged" size="small" variant="tonal">{{ t('EmailView.filter.flagged') }}</v-chip>
                        </v-chip-group>
                        <v-chip
                            v-if="activeTag"
                            size="small"
                            variant="tonal"
                            closable
                            :color="activeTag.color"
                            @click:close="setTagFilter('')"
                        >
                            {{ tagLabel(activeTag) }}
                        </v-chip>
                        <v-spacer />
                        <span class="mail__total">{{ t('EmailView.total', { count: total }) }}</span>
                    </template>
                </div>

                <div ref="listEl" class="mail__rows" @scroll.passive="onListScroll">
                    <div v-if="loading && !emails.length" class="mail__state">
                        <v-progress-circular indeterminate size="28" width="3" color="primary" />
                        <div>{{ t('EmailView.loading') }}</div>
                    </div>
                    <v-alert v-else-if="error" type="error" variant="tonal" density="compact" class="ma-3">
                        {{ error }}
                        <template #append>
                            <v-btn size="small" variant="text" @click="reload()">{{ t('EmailView.retry') }}</v-btn>
                        </template>
                    </v-alert>
                    <div v-else-if="!emails.length" class="mail__state">
                        <v-icon size="48">{{ searchText || filter || tagFilter ? 'mdi-email-search-outline' : 'mdi-email-check-outline' }}</v-icon>
                        <div>{{ searchText || filter || tagFilter ? t('EmailView.noResults') : t('EmailView.noEmails') }}</div>
                    </div>

                    <div
                        v-for="email in emails"
                        :key="email.uid"
                        class="mail-row"
                        :class="{
                            'mail-row--unseen': !email.seen,
                            'mail-row--active': selected?.uid === email.uid,
                            'mail-row--checked': selection.has(email.uid),
                        }"
                        :data-uid="email.uid"
                        draggable="true"
                        @click="onRowClick(email, $event)"
                        @dragstart="onDragStart(email, $event)"
                        @dragend="dropFolder = ''"
                    >
                        <div class="mail-row__lead" @click.stop>
                            <v-checkbox-btn
                                :model-value="selection.has(email.uid)"
                                density="compact"
                                class="mail-row__check"
                                @update:model-value="toggleSelect(email, $event)"
                            />
                            <span class="mail-row__avatar" :style="{ background: avatarColor(email.from) }">{{ initials(email) }}</span>
                        </div>
                        <div class="mail-row__main">
                            <div class="mail-row__top">
                                <span class="mail-row__from">{{ rowSender(email) }}</span>
                                <v-icon v-if="email.answered" size="x-small" :title="t('EmailView.answered')">mdi-reply</v-icon>
                                <v-icon v-if="email.forwarded" size="x-small" :title="t('EmailView.forwarded')">mdi-share</v-icon>
                                <v-icon v-if="email.has_attachments" size="x-small" :title="t('EmailView.attachments')">mdi-paperclip</v-icon>
                                <span class="mail-row__date">{{ formatDate(email.date) }}</span>
                            </div>
                            <div class="mail-row__subject">{{ email.subject || t('EmailView.noSubject') }}</div>
                            <div v-if="email.cv || rowTags(email).length || (inJunk && email.spam?.reason)" class="mail-row__meta">
                                <v-chip v-if="email.cv" size="x-small" variant="tonal" color="primary" :prepend-icon="email.cv.src === 'V' ? 'mdi-truck-outline' : 'mdi-account-outline'">
                                    {{ email.cv.name }}
                                </v-chip>
                                <v-chip v-for="tag in rowTags(email)" :key="tag.key" size="x-small" variant="tonal" :color="tag.color">
                                    {{ tagLabel(tag) }}
                                </v-chip>
                                <span v-if="inJunk && email.spam?.reason" class="mail-row__reason">
                                    <v-icon size="x-small">mdi-shield-alert-outline</v-icon>
                                    {{ email.spam.reason }}
                                </span>
                            </div>
                        </div>
                        <!-- Schnellaktionen beim Überfahren: ein Klick, ohne die Nachricht zu öffnen -->
                        <div class="mail-row__quick" @click.stop>
                            <v-btn
                                :icon="inJunk ? 'mdi-shield-check-outline' : 'mdi-alert-octagon-outline'"
                                size="x-small"
                                variant="text"
                                :color="inJunk ? 'success' : 'warning'"
                                :title="inJunk ? t('EmailView.notSpam') : t('EmailView.markSpam')"
                                @click="act(inJunk ? 'ham' : 'spam', [email])"
                            />
                            <v-btn
                                :icon="email.seen ? 'mdi-email-outline' : 'mdi-email-open-outline'"
                                size="x-small"
                                variant="text"
                                :title="email.seen ? t('EmailView.markUnread') : t('EmailView.markRead')"
                                @click="toggleSeen(email)"
                            />
                            <v-btn icon="mdi-tag-outline" size="x-small" variant="text" :title="t('EmailView.tags.title')" @click="openTagMenu($event, [email])" />
                            <v-btn icon="mdi-archive-arrow-down-outline" size="x-small" variant="text" :title="t('EmailView.archive')" @click="act('archive', [email])" />
                            <v-btn icon="mdi-delete-outline" size="x-small" variant="text" :title="t('EmailView.delete')" @click="act('trash', [email])" />
                        </div>
                        <v-btn
                            :icon="email.flagged ? 'mdi-star' : 'mdi-star-outline'"
                            size="x-small"
                            variant="text"
                            class="mail-row__star"
                            :class="{ 'mail-row__star--on': email.flagged }"
                            :color="email.flagged ? 'amber-darken-2' : undefined"
                            :title="t('EmailView.flag')"
                            @click.stop="act(email.flagged ? 'unflag' : 'flag', [email])"
                        />
                    </div>

                    <div v-if="emails.length && page < pages" class="mail__more">
                        <v-btn variant="text" size="small" :loading="loadingMore" @click="loadMore">{{ t('EmailView.loadMore') }}</v-btn>
                    </div>
                </div>
            </section>

            <!-- ==================== Lesebereich ==================== -->
            <section class="mail__reader">
                <div v-if="!selected" class="mail__state">
                    <v-icon size="56">mdi-email-open-outline</v-icon>
                    <div>{{ t('EmailView.selectHint') }}</div>
                    <div class="mail__hint">{{ t('EmailView.shortcutHint') }}</div>
                </div>

                <template v-else>
                    <div class="mail__toolbar mail__toolbar--reader">
                        <v-btn v-if="mobile" icon="mdi-arrow-left" size="small" variant="text" :title="t('EmailView.back')" @click="closeReader" />
                        <v-btn variant="tonal" color="primary" size="small" prepend-icon="mdi-reply" @click="compose('reply')">{{ t('EmailView.reply') }}</v-btn>
                        <v-btn icon="mdi-reply-all" size="small" variant="text" :title="t('EmailView.replyAll')" @click="compose('replyAll')" />
                        <v-btn icon="mdi-share" size="small" variant="text" :title="t('EmailView.forward')" @click="compose('forward')" />
                        <v-divider vertical class="mx-1" />
                        <v-btn icon="mdi-archive-arrow-down-outline" size="small" variant="text" :title="t('EmailView.archive')" @click="act('archive', [selected])" />
                        <v-btn
                            :icon="inJunk ? 'mdi-shield-check-outline' : 'mdi-alert-octagon-outline'"
                            size="small"
                            variant="text"
                            :title="inJunk ? t('EmailView.notSpam') : t('EmailView.markSpam')"
                            @click="act(inJunk ? 'ham' : 'spam', [selected])"
                        />
                        <v-btn icon="mdi-delete-outline" size="small" variant="text" :title="t('EmailView.delete')" @click="act('trash', [selected])" />
                        <v-menu>
                            <template #activator="{ props: menuProps }">
                                <v-btn v-bind="menuProps" icon="mdi-folder-move-outline" size="small" variant="text" :title="t('EmailView.moveTo')" />
                            </template>
                            <v-list density="compact">
                                <v-list-item
                                    v-for="folder in sortedFolders.filter(f => !f.noSelect && f.name !== currentFolder)"
                                    :key="folder.name"
                                    :prepend-icon="folderIcon(folder)"
                                    :title="folderLabel(folder)"
                                    @click="act('move', [selected], folder.name)"
                                />
                            </v-list>
                        </v-menu>
                        <v-btn icon="mdi-email-outline" size="small" variant="text" :title="t('EmailView.markUnread')" @click="act('unseen', [selected]); closeReader()" />
                        <v-btn icon="mdi-tag-outline" size="small" variant="text" :title="t('EmailView.tags.title')" @click="openTagMenu($event, [selected])" />
                        <v-btn icon="mdi-filter-plus-outline" size="small" variant="text" :title="t('EmailView.rules.fromMessage')" @click="openRules(selected)" />
                        <v-spacer />
                        <v-btn icon="mdi-chevron-up" size="small" variant="text" :title="t('EmailView.previous')" :disabled="!neighbour(-1)" @click="step(-1)" />
                        <v-btn icon="mdi-chevron-down" size="small" variant="text" :title="t('EmailView.next')" :disabled="!neighbour(1)" @click="step(1)" />
                        <v-btn v-if="!mobile" icon="mdi-close" size="small" variant="text" :title="t('EmailView.close')" @click="closeReader" />
                    </div>

                    <div class="mail__content">
                        <h2 class="mail__subject">{{ selected.subject || t('EmailView.noSubject') }}</h2>

                        <div v-if="rowTags(selected).length" class="mail__tags">
                            <v-chip
                                v-for="tag in rowTags(selected)"
                                :key="tag.key"
                                size="small"
                                variant="tonal"
                                closable
                                :color="tag.color"
                                :close-label="t('EmailView.tags.removeFrom')"
                                @click:close="act('untag', [selected], '', tag.key)"
                            >
                                {{ tagLabel(tag) }}
                            </v-chip>
                        </div>

                        <div class="mail__sender">
                            <span class="mail-row__avatar mail-row__avatar--lg" :style="{ background: avatarColor(selected.from) }">{{ initials(selected) }}</span>
                            <div class="mail__sender-text">
                                <div>
                                    <strong>{{ selected.from_name || selected.from }}</strong>
                                    <span v-if="selected.from_name" class="mail__address">&lt;{{ selected.from }}&gt;</span>
                                </div>
                                <div class="mail__address">
                                    {{ t('EmailView.to') }}: {{ body?.to || selected.to }}
                                    <template v-if="body?.cc || selected.cc"> · {{ t('EmailView.cc') }}: {{ body?.cc || selected.cc }}</template>
                                </div>
                            </div>
                            <div class="mail__sender-side">
                                <span class="mail__address">{{ formatDateLong(selected.date) }}</span>
                                <v-chip
                                    v-if="selected.cv"
                                    size="small"
                                    variant="tonal"
                                    color="primary"
                                    :prepend-icon="selected.cv.src === 'V' ? 'mdi-truck-outline' : 'mdi-account-outline'"
                                    append-icon="mdi-open-in-new"
                                    @click="openCv(selected.cv)"
                                >
                                    {{ selected.cv.name }}
                                </v-chip>
                            </div>
                        </div>

                        <!-- Einstufung des Spamfilters mit Begründung -->
                        <v-alert
                            v-if="selected.spam?.verdict === 'spam'"
                            type="warning"
                            variant="tonal"
                            density="compact"
                            icon="mdi-shield-alert-outline"
                        >
                            <strong>{{ t('EmailView.spam.banner.' + (selected.spam.source === 'user' ? 'user' : 'auto')) }}</strong>
                            <span v-if="selected.spam.reason && selected.spam.source !== 'user'"> {{ selected.spam.reason }}</span>
                            <template #append>
                                <v-btn size="small" variant="text" @click="act('ham', [selected])">{{ t('EmailView.notSpam') }}</v-btn>
                            </template>
                        </v-alert>

                        <v-alert
                            v-if="hasRemoteImages && !showRemote"
                            type="info"
                            variant="tonal"
                            density="compact"
                            icon="mdi-image-off-outline"
                        >
                            {{ t('EmailView.remoteBlocked') }}
                            <template #append>
                                <v-btn size="small" variant="text" @click="allowRemote(false)">{{ t('EmailView.remoteShow') }}</v-btn>
                                <v-btn size="small" variant="text" @click="allowRemote(true)">{{ t('EmailView.remoteAlways') }}</v-btn>
                            </template>
                        </v-alert>

                        <div v-if="loadingBody" class="mail__state mail__state--inline">
                            <v-progress-circular indeterminate size="24" width="2" color="primary" />
                        </div>
                        <v-alert v-else-if="bodyError" type="error" variant="tonal" density="compact">{{ bodyError }}</v-alert>
                        <template v-else-if="body">
                            <div v-if="files.length" class="mail__attachments">
                                <v-chip
                                    v-for="(att, i) in files"
                                    :key="i"
                                    size="small"
                                    variant="outlined"
                                    :prepend-icon="fileIcon(att)"
                                    :title="t('EmailView.download')"
                                    @click="download(att)"
                                >
                                    {{ att.filename }}
                                    <span class="mail__size">{{ formatSize(att.size) }}</span>
                                    <!-- Mit LxCars: Bild oder PDF an den Fahrzeugscheinscanner geben, danach geht es zum Anlegen -->
                                    <template v-if="scanOffered && canScan(att)" #append>
                                        <v-btn
                                            class="mail__scan"
                                            icon
                                            size="x-small"
                                            variant="text"
                                            color="primary"
                                            :title="t('EmailView.scan.button')"
                                            :aria-label="t('EmailView.scan.button')"
                                            :loading="!!scanning[scanKey(att)]"
                                            @click.stop="scan(att, scanSender)"
                                        >
                                            <v-icon size="18">mdi-card-search-outline</v-icon>
                                        </v-btn>
                                    </template>
                                </v-chip>
                            </div>
                            <div class="mail__paper">
                                <EmailBodyFrame
                                    :html="body.body_html || ''"
                                    :text="body.body_text || ''"
                                    :attachments="body.attachments || []"
                                    :allow-remote="showRemote"
                                    :title="selected.subject"
                                />
                            </div>
                        </template>
                    </div>
                </template>
            </section>
        </div>

        <EmailComposeDialog v-model="showCompose" :initial="composeInitial" :account-id="currentAccount" @sent="onSent" />
        <EmailSpamDialog v-model="showSpam" :junk-folder="junkFolder" :account-id="currentAccount" @changed="refresh()" />
        <EmailTagsDialog v-model="showTags" :tags="tags" @saved="tags = $event" />
        <EmailRulesDialog v-model="showRules" :folders="ruleFolders" :tags="ruleTags" :seed="ruleSeed" :account-id="currentAccount" @changed="refresh()" />

        <!-- Schlagwörter setzen: ein Menü für Zeile, Lesebereich und Auswahl -->
        <v-menu v-model="tagMenu.show" :target="tagMenu.target" :close-on-content-click="false" location="bottom start">
            <v-list density="compact" min-width="220">
                <v-list-item v-for="(tag, i) in tags" :key="tag.key" @click="toggleTag(tag)">
                    <template #prepend>
                        <v-icon size="small" :color="tag.color">
                            {{ tagState(tag) === 'all' ? 'mdi-checkbox-marked' : tagState(tag) === 'some' ? 'mdi-minus-box' : 'mdi-checkbox-blank-outline' }}
                        </v-icon>
                    </template>
                    <v-list-item-title>{{ tagLabel(tag) }}</v-list-item-title>
                    <template v-if="i < 9" #append>
                        <kbd class="mail__key">{{ i + 1 }}</kbd>
                    </template>
                </v-list-item>
                <v-list-item v-if="!tags.length" disabled :title="t('EmailView.tags.empty')" />
                <v-divider />
                <v-list-item prepend-icon="mdi-cog-outline" :title="t('EmailView.tags.manage')" @click="tagMenu.show = false; showTags = true" />
            </v-list>
        </v-menu>

        <!-- Tastenkürzel -->
        <v-dialog v-model="showHelp" max-width="460">
            <v-card>
                <v-card-title class="mail__dialoghead">
                    <v-icon size="small" class="mr-2">mdi-keyboard-outline</v-icon>
                    <span class="text-subtitle-1">{{ t('EmailView.shortcuts.title') }}</span>
                    <v-spacer />
                    <v-btn icon="mdi-close" size="x-small" variant="text" :title="t('EmailView.close')" @click="showHelp = false" />
                </v-card-title>
                <v-divider />
                <v-card-text>
                    <div v-for="s in SHORTCUTS" :key="s.label" class="mail__shortcut">
                        <span><kbd v-for="k in s.keys" :key="k">{{ k === 'Del' ? t('EmailView.shortcuts.keyDelete') : k }}</kbd></span>
                        <span>{{ t('EmailView.shortcuts.' + s.label) }}</span>
                    </div>
                </v-card-text>
            </v-card>
        </v-dialog>

        <!-- Rückgängig -->
        <v-snackbar v-model="undoBar.show" :timeout="8000" location="bottom">
            {{ undoBar.text }}
            <template #actions>
                <v-btn v-if="undoBar.undo" variant="text" color="primary" @click="runUndo">{{ t('EmailView.undo') }}</v-btn>
                <v-btn v-if="undoBar.details" variant="text" @click="undoBar.show = false; showSpam = true">{{ t('EmailView.show') }}</v-btn>
                <v-btn icon="mdi-close" size="small" variant="text" :title="t('EmailView.close')" @click="undoBar.show = false" />
            </template>
        </v-snackbar>
    </v-container>
</template>

<script setup>
import { ref, reactive, computed, watch, onMounted, onBeforeUnmount, nextTick } from 'vue'
import axios from 'axios'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import { useEmailScan } from '@/core/composables/useEmailScan.js'
import { useDisplay } from 'vuetify'
import { entityRoute } from '@/core/constants/routes.js'
import * as toast from '@/core/utils/toasts.js'
import NavbarView from '@/core/components/navbar/navbar.view.vue'
import EmailBodyFrame from './components/email-body-frame.vue'
import EmailComposeDialog from './components/email-compose.dialog.vue'
import EmailSpamDialog from './components/email-spam.dialog.vue'
import EmailTagsDialog from './components/email-tags.dialog.vue'
import EmailRulesDialog from './components/email-rules.dialog.vue'
import ScheduledButton from '@/core/components/scheduled/scheduled.button.vue'

const PAGE_SIZE = 50
const REFRESH_MS = 90000
const REMOTE_KEY = 'oserp-email-remote-images'
const ACCOUNT_KEY = 'oserp-email-account'
const ROLE_ORDER = ['inbox', 'drafts', 'sent', 'archive', 'junk', 'trash']
const ROLE_ICONS = {
    inbox: 'mdi-inbox', drafts: 'mdi-file-edit-outline', sent: 'mdi-send-outline',
    archive: 'mdi-archive-outline', junk: 'mdi-alert-octagon-outline', trash: 'mdi-delete-outline',
}
const SHORTCUTS = [
    { keys: ['J', '↓'], label: 'next' },
    { keys: ['K', '↑'], label: 'previous' },
    { keys: ['R'], label: 'reply' },
    { keys: ['A'], label: 'replyAll' },
    { keys: ['F'], label: 'forward' },
    { keys: ['N'], label: 'compose' },
    { keys: ['E'], label: 'archive' },
    { keys: ['S'], label: 'spam' },
    { keys: ['Del'], label: 'delete' },
    { keys: ['U'], label: 'unread' },
    { keys: ['M'], label: 'flag' },
    { keys: ['1–9'], label: 'tag' },
    { keys: ['X'], label: 'select' },
    { keys: ['/'], label: 'search' },
    { keys: ['Z'], label: 'undo' },
    { keys: ['Esc'], label: 'close' },
]

const { t, locale } = useI18n()
const route = useRoute()
const router = useRouter()
const { mdAndDown: mobile } = useDisplay()

// ---------- Zustand ----------
// Postfächer: [{id, address, name}] — id 0 ist das eigene, die anderen sind weitere
// E-Mail-Adressen der Firma (Firmenkonfiguration → E-Mail). Alles Weitere (Ordner,
// Liste, Lesebereich) gehört immer zum gewählten Postfach.
const accounts = ref([])
const currentAccount = ref(0)
const accountCounts = reactive({})   // ungelesen im Posteingang der nicht gewählten Postfächer
const folders = ref([])
const currentFolder = ref('INBOX')
const emails = ref([])
const total = ref(0)
const page = ref(1)
const pages = ref(0)
const loading = ref(false)
const loadingMore = ref(false)
const error = ref('')
const configError = ref(false)
const searchText = ref('')
const searchBody = ref(false)
const filter = ref('')
const tags = ref([])            // Schlagwörter der Firma: [{key, name, color}]
const tagFilter = ref('')
const showTags = ref(false)
const tagMenu = reactive({ show: false, target: null, rows: [] })
const showRules = ref(false)
const ruleSeed = ref(null)

const selected = ref(null)
const body = ref(null)
const loadingBody = ref(false)
const bodyError = ref('')
const showRemote = ref(false)
const selection = reactive(new Set())

const showCompose = ref(false)
const composeInitial = ref({})
const showSpam = ref(false)
const showHelp = ref(false)
const spamBusy = ref(false)
const dropFolder = ref('')
const undoBar = reactive({ show: false, text: '', undo: null, details: false })

// Schmale Geräte zeigen eine Spalte: folders | list | reader
const pane = ref('list')
const layout = ref(null)
const listEl = ref(null)
const searchField = ref(null)
const layoutHeight = ref('70vh')
const bodyCache = new Map()
let refreshTimer = null
let loadToken = 0

// ---------- Ordner ----------
const sortedFolders = computed(() => {
    const rank = (f) => { const i = ROLE_ORDER.indexOf(f.role); return i < 0 ? ROLE_ORDER.length : i }
    return [...folders.value].sort((a, b) => rank(a) - rank(b) || folderLabel(a).localeCompare(folderLabel(b)))
})
const folderByRole = (role) => folders.value.find(f => f.role === role)?.name || ''
const junkFolder = computed(() => folderByRole('junk'))
const inJunk = computed(() => currentFolder.value !== '' && currentFolder.value === junkFolder.value)

function folderLabel(folder) {
    if (folder.role) return t('EmailView.folder.' + folder.role)
    const d = folder.delimiter
    return d && folder.name.includes(d) ? folder.name.slice(folder.name.lastIndexOf(d) + d.length) : folder.name
}
const folderIcon = (folder) => ROLE_ICONS[folder.role] || 'mdi-folder-outline'

/** Aufruf des E-Mail-Moduls für das gewählte Postfach (oder ausdrücklich ein anderes) */
async function api(payload, account = currentAccount.value) {
    const resp = await axios.post('/api/email/', { ...payload, account_id: account })
    if (!resp.data.success) {
        const err = new Error(resp.data.text || t('EmailView.unknownError'))
        err.code = resp.data.text
        throw err
    }
    return resp.data.payload
}

async function loadFolders() {
    const account = currentAccount.value
    try {
        const list = (await api({ action: 'getEmailFolders' })).folders
        if (account === currentAccount.value) folders.value = list
    } catch (err) {
        if (account === currentAccount.value && err.code === 'EMAIL_NOT_CONFIGURED') configError.value = true
    }
}

// ---------- Postfächer ----------
/** Arten von Postfächern: own = das eigene des Mitarbeiters, company = Hauptpostfach der Firma, extra = weitere Adresse */
const ACCOUNT_ICONS = { own: 'mdi-account-circle-outline', company: 'mdi-domain', extra: 'mdi-email-multiple-outline' }

/**
 * Name eines Postfachs in der Liste: die Bezeichnung aus der Konfiguration, sonst die
 * Adresse. Nur das eigene Postfach des Mitarbeiters (Benutzereinstellungen) heißt „Mein Postfach".
 */
const accountLabel = (account) => account.kind === 'own'
    ? t('EmailView.accounts.own')
    : (account.name || account.address || t('EmailView.accounts.main'))

/** Ungelesen im Posteingang: beim gewählten Postfach aus der Ordnerliste, sonst aus dem Zähler */
const accountUnseen = (account) => account.id === currentAccount.value
    ? (folders.value.find(f => f.role === 'inbox')?.unseen || 0)
    : (accountCounts[account.id] || 0)

async function loadAccounts() {
    try {
        accounts.value = (await api({ action: 'getEmailAccounts' }, 0)).accounts || []
    } catch {
        accounts.value = []   // ohne Liste bleibt es beim Standardpostfach
    }
}

async function loadAccountCounts() {
    const ids = accounts.value.map(a => a.id).filter(id => id !== currentAccount.value)
    if (!ids.length) return
    try {
        Object.assign(accountCounts, (await api({ action: 'getEmailAccountCounts', account_ids: ids }, 0)).counts)
    } catch { /* Zähler sind Beiwerk */ }
}

function selectAccount(id) {
    if (id !== currentAccount.value) {
        currentAccount.value = id
        try { localStorage.setItem(ACCOUNT_KEY, String(id)) } catch { /* ohne Merken */ }
        configError.value = false
        folders.value = []
    }
    selectFolder('INBOX')
}

// ---------- Liste ----------
async function loadEmails({ append = false, silent = false } = {}) {
    const token = ++loadToken
    if (append) loadingMore.value = true
    else if (!silent) loading.value = true
    if (!silent) error.value = ''
    try {
        const data = await api({
            action: 'getAllEmails',
            folder: currentFolder.value,
            page: append ? page.value + 1 : 1,
            limit: PAGE_SIZE,
            search: searchText.value || '',
            search_body: searchBody.value,
            filter: filter.value,
            tag: tagFilter.value,
        })
        if (token !== loadToken) return   // inzwischen wurde etwas anderes angefordert
        if (append) {
            const known = new Set(emails.value.map(e => e.uid))
            emails.value.push(...data.emails.filter(e => !known.has(e.uid)))
            page.value += 1
        } else if (silent && page.value > 1) {
            // Hintergrundabruf bei längerer Liste: nur Neues oben einfügen
            const known = new Set(emails.value.map(e => e.uid))
            emails.value.unshift(...data.emails.filter(e => !known.has(e.uid)))
        } else {
            emails.value = data.emails
            page.value = 1
        }
        total.value = data.total
        pages.value = data.pages
        if (selected.value) {
            // Auswahl behalten und mit den frischen Kennzeichen abgleichen
            const fresh = emails.value.find(e => e.uid === selected.value.uid)
            if (fresh) selected.value = fresh
        }
    } catch (err) {
        if (token !== loadToken) return
        if (err.code === 'EMAIL_NOT_CONFIGURED') {
            configError.value = true
            error.value = t('EmailView.noConfig')
        } else if (!silent) error.value = err.message
    } finally {
        if (token === loadToken) {
            loading.value = false
            loadingMore.value = false
        }
    }
}

function reload() {
    selection.clear()
    return loadEmails()
}

async function refresh({ silent = false } = {}) {
    loadAccountCounts()
    await Promise.all([loadEmails({ silent }), loadFolders()])
    if (currentFolder.value === 'INBOX') runSpamCheck()
}

function loadMore() {
    if (!loadingMore.value && page.value < pages.value) loadEmails({ append: true })
}

function onListScroll(event) {
    const el = event.target
    if (el.scrollHeight - el.scrollTop - el.clientHeight < 300) loadMore()
}

function selectFolder(name) {
    currentFolder.value = name
    searchText.value = ''
    filter.value = ''
    tagFilter.value = ''
    selection.clear()
    closeReader()
    emails.value = []
    pane.value = 'list'
    refresh()
}

// ---------- Schlagwörter ----------
// Am Mailserver stehen sie als IMAP-Keywords an der Nachricht (email.keywords);
// Name und Farbe kommen aus der Firmenkonfiguration.
async function loadTags() {
    try {
        tags.value = (await api({ action: 'getEmailTags' })).tags
    } catch { /* ohne Schlagwörter weiterarbeiten */ }
}

// Die fünf Vorgaben ($label1 … $label5, wie in Thunderbird) heißen in jeder Sprache anders
function tagLabel(tag) {
    if (tag.name) return tag.name
    const preset = /^\$label([1-5])$/.exec(tag.key)
    return preset ? t('EmailView.tags.defaults.label' + preset[1]) : tag.key
}

const rowTags = (email) => email?.keywords?.length ? tags.value.filter(tag => email.keywords.includes(tag.key)) : []
const activeTag = computed(() => tags.value.find(tag => tag.key === tagFilter.value) || null)

function setTagFilter(key) {
    tagFilter.value = key
    closeReader()
    pane.value = 'list'
    reload()
}

/** Menü am Knopf öffnen; rows = null meint die Auswahl */
function openTagMenu(event, rows) {
    const box = event.currentTarget.getBoundingClientRect()
    tagMenu.rows = rows || emails.value.filter(e => selection.has(e.uid))
    // Koordinaten statt Element: Der Knopf in der Zeile verschwindet, sobald die Maus sie verlässt
    tagMenu.target = [box.left, box.bottom]
    tagMenu.show = true
}

function tagState(tag) {
    const having = tagMenu.rows.filter(e => e.keywords?.includes(tag.key)).length
    return having === 0 ? 'none' : having === tagMenu.rows.length ? 'all' : 'some'
}

/** Schlagwort umschalten: Tragen es alle, wird es entfernt — sonst bekommen es alle */
function toggleTag(tag, rows = tagMenu.rows) {
    if (!rows.length) return
    const all = rows.every(e => e.keywords?.includes(tag.key))
    act(all ? 'untag' : 'tag', rows, '', tag.key)
}

function onDropTag(tag, event) {
    dropFolder.value = ''
    let uids = []
    try {
        uids = JSON.parse(event.dataTransfer.getData('application/x-oserp-email') || '[]')
    } catch { /* fremdes Ziehgut */ }
    const list = emails.value.filter(e => uids.includes(e.uid))
    if (list.length) act('tag', list, '', tag.key)
}

// ---------- Filterregeln ----------
// Ziele für den Regel-Dialog: Ordner (ohne Posteingang, Spam, Papierkorb, Entwürfe) und Schlagwörter
const ruleFolders = computed(() => sortedFolders.value
    .filter(f => !f.noSelect && !['inbox', 'junk', 'trash', 'drafts'].includes(f.role))
    .map(f => ({ name: f.name, label: folderLabel(f) })))
const ruleTags = computed(() => tags.value.map(tag => ({ key: tag.key, label: tagLabel(tag), color: tag.color })))

/** Regeln öffnen; mit einer Nachricht gleich eine neue Regel für deren Absender beginnen */
function openRules(email = null) {
    ruleSeed.value = email?.from
        ? { name: email.from_name || email.from, conditions: [{ field: 'from', op: 'is', value: email.from }] }
        : null
    showRules.value = true
}

// ---------- Spamfilter ----------
// Nach dem Laden des Posteingangs: Neues beurteilen lassen. Läuft der Dienst
// oserp-email-eingang, ist hier in aller Regel nichts mehr zu tun.
async function runSpamCheck() {
    if (spamBusy.value) return
    spamBusy.value = true
    const account = currentAccount.value
    try {
        const data = await api({ action: 'checkSpam' })
        if (data.moved?.length && account === currentAccount.value) {
            if (currentFolder.value === 'INBOX') removeRows(data.moved.map(m => m.uid))
            loadFolders()
            Object.assign(undoBar, {
                show: true,
                text: t('EmailView.spam.autoMoved', { count: data.moved.length }, data.moved.length),
                undo: null,
                details: true,
            })
        }
    } catch {
        // Der Filter ist Beiwerk: Ein Fehler hier darf das Lesen nicht stören
    } finally {
        spamBusy.value = false
    }
}

// ---------- Lesen ----------
const bodyKey = (uid) => currentAccount.value + '|' + currentFolder.value + '|' + uid

async function openEmail(email) {
    selected.value = email
    pane.value = 'reader'
    bodyError.value = ''
    showRemote.value = remoteAllowedFor(email.from)
    const account = currentAccount.value
    const key = bodyKey(email.uid)
    const current = () => account === currentAccount.value && selected.value?.uid === email.uid
    if (bodyCache.has(key)) {
        body.value = bodyCache.get(key)
        loadingBody.value = false
    } else {
        body.value = null
        loadingBody.value = true
    }
    if (!email.seen) {
        email.seen = true
        bumpUnseen(currentFolder.value, -1)
    }
    if (bodyCache.has(key)) return
    try {
        const data = await api({ action: 'getEmail', uid: email.uid, folder: currentFolder.value })
        bodyCache.set(key, data)
        if (bodyCache.size > 40) bodyCache.delete(bodyCache.keys().next().value)
        if (current()) body.value = data
    } catch (err) {
        if (current()) bodyError.value = err.message
    } finally {
        if (current()) loadingBody.value = false
    }
}

function closeReader() {
    selected.value = null
    body.value = null
    if (pane.value === 'reader') pane.value = 'list'
}

const files = computed(() => (body.value?.attachments || []).filter(a => !(a.inline && a.content_id && /^image\//.test(a.content_type || ''))))
const hasRemoteImages = computed(() => /<img[^>]+src\s*=\s*["']?https?:|url\(\s*["']?https?:/i.test(body.value?.body_html || ''))

function remoteAllowedFor(address) {
    try {
        return JSON.parse(localStorage.getItem(REMOTE_KEY) || '[]').includes(address)
    } catch {
        return false
    }
}

function allowRemote(always) {
    showRemote.value = true
    if (!always || !selected.value?.from) return
    try {
        const list = JSON.parse(localStorage.getItem(REMOTE_KEY) || '[]')
        if (!list.includes(selected.value.from)) list.push(selected.value.from)
        localStorage.setItem(REMOTE_KEY, JSON.stringify(list.slice(-500)))
    } catch { /* ohne Merken */ }
}

function neighbour(delta) {
    if (!selected.value) return null
    const i = emails.value.findIndex(e => e.uid === selected.value.uid)
    return i < 0 ? null : emails.value[i + delta] || null
}

function step(delta) {
    const target = selected.value ? neighbour(delta) : emails.value[0]
    if (!target) return
    openEmail(target)
    nextTick(() => listEl.value?.querySelector(`[data-uid="${target.uid}"]`)?.scrollIntoView({ block: 'nearest' }))
}

function openCv(cv) {
    const target = entityRoute(cv.src === 'V' ? 'vendor' : 'customer', cv.id)
    if (target) router.push(target)
}

// ---------- Auswahl, Ziehen ----------
let lastClicked = null

function onRowClick(email, event) {
    if (event.ctrlKey || event.metaKey) {
        toggleSelect(email, !selection.has(email.uid))
    } else if (event.shiftKey && lastClicked) {
        const a = emails.value.findIndex(e => e.uid === lastClicked)
        const b = emails.value.findIndex(e => e.uid === email.uid)
        if (a >= 0 && b >= 0) emails.value.slice(Math.min(a, b), Math.max(a, b) + 1).forEach(e => selection.add(e.uid))
    } else {
        openEmail(email)
    }
    lastClicked = email.uid
}

function toggleSelect(email, on) {
    if (on) selection.add(email.uid)
    else selection.delete(email.uid)
    lastClicked = email.uid
}

function toggleAll(on) {
    selection.clear()
    if (on) emails.value.forEach(e => selection.add(e.uid))
}

function onDragStart(email, event) {
    const uids = selection.has(email.uid) ? [...selection] : [email.uid]
    event.dataTransfer.setData('application/x-oserp-email', JSON.stringify(uids))
    event.dataTransfer.effectAllowed = 'move'
}

function onDropFolder(folder, event) {
    dropFolder.value = ''
    if (folder.noSelect || folder.name === currentFolder.value) return
    let uids = []
    try {
        uids = JSON.parse(event.dataTransfer.getData('application/x-oserp-email') || '[]')
    } catch { /* fremdes Ziehgut */ }
    const list = emails.value.filter(e => uids.includes(e.uid))
    if (!list.length) return
    // In den Spamordner bzw. heraus ziehen heißt: lernen
    if (folder.role === 'junk') act('spam', list)
    else if (inJunk.value && folder.role === 'inbox') act('ham', list)
    else if (folder.role === 'trash') act('trash', list)
    else act('move', list, folder.name)
}

// ---------- Aktionen ----------
function bumpUnseen(folderName, delta) {
    const folder = folders.value.find(f => f.name === folderName)
    if (folder) folder.unseen = Math.max(0, (folder.unseen || 0) + delta)
}

function removeRows(uids) {
    const gone = new Set(uids)
    if (selected.value && gone.has(selected.value.uid)) {
        // Die nächste Nachricht rückt nach — so arbeitet man einen Posteingang zügig ab
        const next = emails.value.slice(emails.value.findIndex(e => e.uid === selected.value.uid) + 1).find(e => !gone.has(e.uid))
        if (next && !mobile.value) openEmail(next)
        else closeReader()
    }
    const before = emails.value.length
    emails.value = emails.value.filter(e => !gone.has(e.uid))
    total.value = Math.max(0, total.value - (before - emails.value.length))
    uids.forEach(uid => { selection.delete(uid); bodyCache.delete(bodyKey(uid)) })
}

/** Gelesen/ungelesen umschalten; eine gerade geöffnete Nachricht wird dabei geschlossen, sonst wäre sie sofort wieder gelesen. */
function toggleSeen(email) {
    const op = email.seen ? 'unseen' : 'seen'
    if (op === 'unseen' && selected.value?.uid === email.uid) closeReader()
    act(op, [email])
}

/**
 * Aktion auf Nachrichten: sofort in der Oberfläche, dann am Server.
 * Verschiebende Aktionen lassen sich zurücknehmen.
 */
async function act(op, list = null, target = '', tag = '') {
    const rows = list || emails.value.filter(e => selection.has(e.uid))
    if (!rows.length) return
    const uids = rows.map(e => e.uid)
    const folder = currentFolder.value
    const account = currentAccount.value
    const moving = ['move', 'archive', 'trash', 'spam', 'ham'].includes(op)

    if (op === 'seen' || op === 'unseen') {
        rows.forEach(e => {
            if (e.seen !== (op === 'seen')) bumpUnseen(folder, op === 'seen' ? -1 : 1)
            e.seen = op === 'seen'
        })
    } else if (op === 'flag' || op === 'unflag') {
        rows.forEach(e => { e.flagged = op === 'flag' })
    } else if (op === 'tag' || op === 'untag') {
        rows.forEach(e => {
            const rest = (e.keywords || []).filter(k => k !== tag)
            e.keywords = op === 'tag' ? [...rest, tag] : rest
        })
    } else if (moving) {
        bumpUnseen(folder, -rows.filter(e => !e.seen).length)
        removeRows(uids)
    }
    if (!list) selection.clear()

    try {
        const result = await api({ action: 'emailAction', op, folder, uids, target, tag }, account)
        if (!moving) return
        if (account === currentAccount.value) loadFolders()
        const count = rows.length
        const text = result.deleted
            ? t('EmailView.done.deleted', { count }, count)
            : t('EmailView.done.' + op, { count, folder: folderLabel(folders.value.find(f => f.name === result.target) || { name: result.target }) }, count)
        Object.assign(undoBar, {
            show: true,
            text,
            details: false,
            undo: result.deleted || !result.target ? null : { op, folder, result, account },
        })
    } catch (err) {
        toast.error(err.message)
        refresh()
    }
}

async function runUndo() {
    const undo = undoBar.undo
    undoBar.show = false
    undoBar.undo = null
    if (!undo) return
    const { op, folder, result, account } = undo
    const newUids = Object.values(result.uid_map || {})
    // Zurück aus dem Zielordner; Spam/Kein Spam wird dabei wieder umgelernt
    const payload = {
        action: 'emailAction',
        op: op === 'spam' ? 'ham' : op === 'ham' ? 'spam' : 'move',
        folder: result.target,
        target: folder,
        ...(newUids.length ? { uids: newUids } : { message_ids: result.message_ids }),
    }
    try {
        await api(payload, account)   // im Postfach der Aktion, auch wenn inzwischen ein anderes gewählt ist
        toast.success(t('EmailView.undone'))
    } catch (err) {
        toast.error(err.message)
    }
    refresh()
}

// ---------- Verfassen ----------
const subjectPrefix = (prefix, subject) => new RegExp('^\\s*(' + prefix + ')\\s*:', 'i').test(subject || '') ? subject : `${prefix.split('|')[0]}: ${subject || ''}`
const formatAddress = (name, email) => name ? `${name} <${email}>` : email
const escapeHtml = (text) => String(text || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
// Text → Absätze (Leerzeile trennt Absätze, einfacher Umbruch bleibt Umbruch)
const textToHtml = (text) => String(text || '').trim().split(/\n\s*\n/).map(p => `<p>${escapeHtml(p).replace(/\n/g, '<br>')}</p>`).join('')

function compose(mode = '') {
    const mail = selected.value
    if (!mode || !mail) {
        composeInitial.value = {}
        showCompose.value = true
        return
    }
    const content = body.value?.body_text || htmlToText(body.value?.body_html || '')
    const base = {
        origin_uid: mail.uid,
        origin_folder: currentFolder.value,
        origin_mode: mode,
        in_reply_to: mail.message_id || '',
        references: [mail.references, mail.message_id].filter(Boolean).join(' '),
        quote_text: content,
    }
    if (mode === 'forward') {
        const header = [
            t('EmailView.compose.forwardHeader'),
            `${t('EmailView.from')}: ${formatAddress(mail.from_name, mail.from)}`,
            `${t('EmailView.date')}: ${formatDateLong(mail.date)}`,
            `${t('EmailView.subject')}: ${mail.subject || ''}`,
            `${t('EmailView.to')}: ${body.value?.to || mail.to || ''}`,
        ]
        composeInitial.value = {
            ...base,
            in_reply_to: '',
            references: '',
            quote_text: '',
            subject: subjectPrefix('WG|Fwd|Fw', mail.subject),
            quote_html: `<p>${header.map(escapeHtml).join('<br>')}</p>${textToHtml(content)}`,
            attachments: files.value.map(a => ({ ...a })),
        }
    } else {
        const replyTo = mail.reply_to || mail.from
        const others = mode === 'replyAll'
            ? [body.value?.to || mail.to, body.value?.cc || mail.cc].join(',').split(',').map(s => s.trim())
                .filter(s => s && !s.toLowerCase().includes(replyTo.toLowerCase()))
            : []
        const intro = t('EmailView.compose.quoteIntro', { date: formatDateLong(mail.date), name: mail.from_name || mail.from })
        composeInitial.value = {
            ...base,
            to: [mail.reply_to && mail.reply_to !== mail.from ? replyTo : formatAddress(mail.from_name, mail.from)],
            cc: others,
            subject: subjectPrefix('AW|Re', mail.subject),
            quote_html: `<p>${escapeHtml(intro)}</p><blockquote>${textToHtml(content)}</blockquote>`,
        }
    }
    showCompose.value = true
}

function htmlToText(html) {
    const doc = new DOMParser().parseFromString(html.replace(/<(br|\/p|\/div|\/tr|\/li)\b[^>]*>/gi, '$&\n'), 'text/html')
    doc.querySelectorAll('style, script, head').forEach(el => el.remove())
    return (doc.body?.textContent || '').replace(/\n{3,}/g, '\n\n').trim()
}

function onSent(draft) {
    const mail = emails.value.find(e => e.uid === draft.origin_uid)
    if (mail && draft.origin_folder === currentFolder.value) {
        if (draft.origin_mode === 'forward') mail.forwarded = true
        else if (draft.origin_mode) mail.answered = true
    }
    if (folders.value.find(f => f.name === currentFolder.value)?.role === 'sent') refresh({ silent: true })
}

// ---------- Darstellung ----------
function rowSender(email) {
    // In „Gesendet“ und „Entwürfe“ interessiert der Empfänger
    const role = folders.value.find(f => f.name === currentFolder.value)?.role
    if (role === 'sent' || role === 'drafts') return email.to || email.from
    return email.from_name || email.from
}

function initials(email) {
    const source = (email.from_name || email.from || '?').replace(/[^\p{L}\p{N} ]/gu, ' ').trim()
    const parts = source.split(/\s+/)
    return ((parts[0]?.[0] || '?') + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase()
}

function avatarColor(address) {
    let hash = 0
    for (const ch of String(address || '')) hash = (hash * 31 + ch.charCodeAt(0)) % 360
    return `hsl(${hash} 45% 45%)`
}

function formatDate(value) {
    const d = new Date(value)
    if (isNaN(d.getTime())) return value || ''
    const now = new Date()
    if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString(locale.value, { hour: '2-digit', minute: '2-digit' })
    if (now - d < 6 * 86400000) return d.toLocaleDateString(locale.value, { weekday: 'short', hour: '2-digit', minute: '2-digit' })
    return d.toLocaleDateString(locale.value, { day: '2-digit', month: '2-digit', year: d.getFullYear() === now.getFullYear() ? undefined : '2-digit' })
}

function formatDateLong(value) {
    const d = new Date(value)
    return isNaN(d.getTime()) ? (value || '') : d.toLocaleString(locale.value, { weekday: 'short', day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' })
}

function formatSize(bytes) {
    if (!bytes) return ''
    if (bytes < 1024) return bytes + ' B'
    if (bytes < 1048576) return Math.round(bytes / 1024) + ' KB'
    return (bytes / 1048576).toFixed(1) + ' MB'
}

function fileIcon(att) {
    const type = att.content_type || ''
    if (type.includes('pdf')) return 'mdi-file-pdf-box'
    if (type.startsWith('image/')) return 'mdi-file-image-outline'
    if (/zip|compressed/.test(type)) return 'mdi-folder-zip-outline'
    if (/sheet|excel|csv/.test(type)) return 'mdi-file-table-outline'
    if (/word|document/.test(type)) return 'mdi-file-document-outline'
    return 'mdi-file-outline'
}

// Fahrzeugscheinscanner (nur mit LxCars) — nicht für selbst geschriebene Post:
// Gesendetes und Entwürfe enthalten Rechnungen und Angebote, keinen Fahrzeugschein
const { scanning, scanKey, canScan, scan } = useEmailScan()
const scanOffered = computed(() => !['sent', 'drafts'].includes(folders.value.find(f => f.name === currentFolder.value)?.role))
/** Absender der geöffneten Nachricht für die Halterdaten — nicht, wenn sie von einer eigenen Adresse kommt (intern weitergeleitet) */
const scanSender = computed(() => {
    const email = String(selected.value?.from || '').trim().toLowerCase()
    if (!email || accounts.value.some(account => (account.address || '').toLowerCase() === email)) return null
    return { email, name: selected.value.from_name || '' }
})

function download(att) {
    const blob = new Blob([Uint8Array.from(atob(att.content_base64), c => c.charCodeAt(0))], { type: att.content_type || 'application/octet-stream' })
    const url = URL.createObjectURL(blob)
    const a = document.createElement('a')
    a.href = url
    a.download = att.filename
    a.click()
    URL.revokeObjectURL(url)
}

// ---------- Tastatur ----------
function onKey(event) {
    if (event.ctrlKey || event.metaKey || event.altKey) return
    if (showCompose.value || showSpam.value || showHelp.value || showTags.value || showRules.value) return
    const el = event.target
    if (el?.closest?.('input, textarea, select, [contenteditable="true"], .v-overlay')) return

    const current = selected.value
    const rows = selection.size ? null : (current ? [current] : null)
    const handlers = {
        j: () => step(1), ArrowDown: () => step(1),
        k: () => step(-1), ArrowUp: () => step(-1),
        r: () => current && compose('reply'),
        a: () => current && compose('replyAll'),
        f: () => current && compose('forward'),
        n: () => compose(),
        e: () => (rows || selection.size) && act('archive', rows),
        s: () => (rows || selection.size) && act(inJunk.value ? 'ham' : 'spam', rows),
        Delete: () => (rows || selection.size) && act('trash', rows),
        u: () => { if (rows || selection.size) { act('unseen', rows); if (rows) closeReader() } },
        m: () => current && act(current.flagged ? 'unflag' : 'flag', [current]),
        x: () => current && toggleSelect(current, !selection.has(current.uid)),
        z: () => undoBar.undo && runUndo(),
        '/': () => searchField.value?.focus(),
        '?': () => { showHelp.value = true },
        Escape: () => { if (selection.size) selection.clear(); else closeReader() },
    }
    // Ziffern 1–9 schalten das n-te Schlagwort um (wie in Thunderbird)
    const digitTag = /^[1-9]$/.test(event.key) ? tags.value[Number(event.key) - 1] : null
    if (digitTag) {
        const targets = rows || emails.value.filter(e => selection.has(e.uid))
        if (!targets.length) return
        event.preventDefault()
        toggleTag(digitTag, targets)
        return
    }
    const handler = handlers[event.key] || handlers[event.key.toLowerCase()]
    if (!handler) return
    event.preventDefault()
    handler()
}

// ---------- Rahmen ----------
function fitHeight() {
    if (!layout.value) return
    const top = layout.value.getBoundingClientRect().top + window.scrollY
    layoutHeight.value = Math.max(420, window.innerHeight - top - 16) + 'px'
}

function onVisible() {
    if (document.visibilityState === 'visible') refresh({ silent: true })
}

watch(mobile, () => nextTick(fitHeight))

// Sprung aus der Infoleiste, während das E-Mail-Programm schon offen ist: Postfach wechseln
watch(() => route.query.account, (value) => {
    if (value === undefined || route.name !== 'emails') return
    const wanted = Number(value)
    if (accounts.value.some(a => a.id === wanted) && wanted !== currentAccount.value) selectAccount(wanted)
    const { account, ...rest } = route.query
    router.replace({ query: rest })
})

onMounted(async () => {
    window.addEventListener('keydown', onKey)
    window.addEventListener('resize', fitHeight)
    document.addEventListener('visibilitychange', onVisible)
    refreshTimer = setInterval(() => {
        if (document.visibilityState === 'visible' && !searchText.value && !filter.value && !tagFilter.value) refresh({ silent: true })
    }, REFRESH_MS)

    // Postfach: aus dem Link (Firmenkonfiguration → Weitere E-Mail-Adressen), sonst das zuletzt gewählte
    await loadAccounts()
    let wanted = Number(route.query.account)
    if (route.query.account === undefined) {
        try { wanted = Number(localStorage.getItem(ACCOUNT_KEY)) } catch { wanted = 0 }
    }
    if (wanted && accounts.value.some(a => a.id === wanted)) currentAccount.value = wanted

    // Empfänger aus Query vorbelegen (E-Mail-Link aus dem Kundenstamm, Modus "interner E-Mail-Client")
    if (route.query.to) {
        composeInitial.value = { to: String(route.query.to).split(/[;,]/).map(s => s.trim()).filter(Boolean) }
        showCompose.value = true
    }
    if (route.query.to || route.query.account !== undefined) {
        const { to, account, ...rest } = route.query
        router.replace({ query: rest })
    }

    await nextTick()
    fitHeight()
    loadTags()
    await refresh()
    fitHeight()
})

onBeforeUnmount(() => {
    window.removeEventListener('keydown', onKey)
    window.removeEventListener('resize', fitHeight)
    document.removeEventListener('visibilitychange', onVisible)
    clearInterval(refreshTimer)
})
</script>

<style scoped>
.mail-page {
    padding: var(--oserp-gap-sm) var(--oserp-page-pad) var(--oserp-gap);
}

.mail {
    display: grid;
    grid-template-columns: 220px minmax(320px, 2fr) minmax(0, 3fr);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: rgb(var(--v-theme-surface));
    overflow: hidden;
}

.mail > * {
    min-width: 0;
    min-height: 0;
}

/* ---------- Ordner ---------- */
.mail__folders {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap);
    background: var(--oserp-surface-soft);
    border-right: 1px solid var(--oserp-border-soft);
    overflow-y: auto;
}

/* Vuetify lässt Block-Knöpfe und Hinweise in einer Flex-Spalte mitwachsen */
.mail__folders > .v-btn,
.mail__content > * {
    flex: 0 0 auto;
}

.mail__folderlist {
    display: flex;
    flex-direction: column;
    gap: 2px;
    flex: 1;
}

.mail__taglist {
    display: flex;
    flex-direction: column;
    gap: 2px;
}

.mail__taghead {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 0 0 0 var(--oserp-gap-sm);
    color: var(--oserp-text-muted);
    font-size: 0.75rem;
    font-weight: 600;
    text-transform: uppercase;
    letter-spacing: 0.04em;
}

/* Postfächer: Trennlinie zu den Ordnern des gewählten Postfachs darunter */
.mail__taglist--accounts {
    padding-bottom: var(--oserp-gap-sm);
    border-bottom: 1px solid var(--oserp-border);
}

/* Überschrift ohne Knopf daneben: gleiche Höhe wie die mit Zahnrad */
.mail__taghead--plain {
    padding-top: var(--oserp-gap-xs);
    padding-bottom: var(--oserp-gap-xs);
}

.mail__tags {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
}

.mail__key {
    padding: 0 6px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    color: var(--oserp-text-muted);
    font-size: 0.75rem;
}

.mail-folder {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    width: 100%;
    padding: 7px var(--oserp-gap-sm);
    border: 0;
    border-radius: var(--oserp-radius-sm);
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 0.875rem;
    text-align: left;
    cursor: pointer;
}

.mail-folder:hover {
    background: var(--oserp-primary-faint);
}

.mail-folder:disabled {
    opacity: 0.5;
    cursor: default;
}

.mail-folder--active {
    background: var(--oserp-primary-soft);
    color: var(--oserp-primary);
    font-weight: 600;
}

.mail-folder--drop {
    outline: 2px dashed var(--oserp-primary);
    outline-offset: -2px;
    background: var(--oserp-primary-soft);
}

.mail-folder--tool {
    color: var(--oserp-text-muted);
}

.mail-folder__name {
    flex: 1;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

.mail-folder__count {
    min-width: 22px;
    padding: 0 6px;
    border-radius: 999px;
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
    font-size: 0.75rem;
    font-weight: 600;
    text-align: center;
}

/* ---------- Liste ---------- */
.mail__list {
    display: flex;
    flex-direction: column;
    border-right: 1px solid var(--oserp-border-soft);
}

.mail__toolbar {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap-sm);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.mail__toolbar--reader {
    flex-wrap: wrap;
}

.mail__filterbar {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
    min-height: 44px;
    padding: 0 var(--oserp-gap-sm);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.mail__total,
.mail__selcount,
.mail__hint,
.mail__address,
.mail__size {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.mail__size {
    margin-left: var(--oserp-gap-xs);
}

.mail__rows {
    flex: 1;
    overflow-y: auto;
}

.mail__state {
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-sm);
    height: 100%;
    min-height: 200px;
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
    text-align: center;
}

.mail__state--inline {
    height: auto;
}

.mail__more {
    display: flex;
    justify-content: center;
    padding: var(--oserp-gap-sm);
}

.mail-row {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap-sm) var(--oserp-gap-sm) var(--oserp-gap-xs);
    border-bottom: 1px solid var(--oserp-border-soft);
    border-left: 3px solid transparent;
    cursor: pointer;
}

.mail-row:hover {
    background: var(--oserp-primary-faint);
}

.mail-row--unseen {
    border-left-color: var(--oserp-primary);
}

.mail-row--unseen .mail-row__from,
.mail-row--unseen .mail-row__subject {
    font-weight: 700;
}

.mail-row--active,
.mail-row--checked {
    background: var(--oserp-primary-soft);
}

.mail-row__lead {
    position: relative;
    flex: 0 0 36px;
    height: 36px;
}

.mail-row__avatar {
    display: flex;
    align-items: center;
    justify-content: center;
    width: 36px;
    height: 36px;
    border-radius: 50%;
    color: #fff;
    font-size: 0.8125rem;
    font-weight: 600;
    flex: 0 0 auto;
}

.mail-row__avatar--lg {
    width: 44px;
    height: 44px;
    font-size: 1rem;
}

/* Auswahlkästchen ersetzt das Kürzel beim Überfahren und bei Auswahl */
.mail-row__check {
    position: absolute;
    inset: 0;
    display: none;
    justify-content: center;
}

.mail-row:hover .mail-row__check,
.mail-row--checked .mail-row__check {
    display: flex;
}

.mail-row:hover .mail-row__lead .mail-row__avatar,
.mail-row--checked .mail-row__lead .mail-row__avatar {
    visibility: hidden;
}

.mail-row__main {
    flex: 1;
    min-width: 0;
}

.mail-row__top {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.mail-row__from {
    flex: 1;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 0.875rem;
}

.mail-row__date {
    flex: 0 0 auto;
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
}

.mail-row__subject {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 0.875rem;
}

.mail-row:not(.mail-row--unseen) .mail-row__subject {
    color: var(--oserp-text-muted);
}

.mail-row__meta {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    margin-top: 2px;
    min-width: 0;
}

.mail-row__reason {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
    font-size: 0.75rem;
    color: var(--oserp-text-muted);
}

.mail-row {
    position: relative;
}

.mail-row__quick {
    position: absolute;
    right: 36px;
    bottom: 4px;
    display: none;
    align-items: center;
    padding: 0 var(--oserp-gap-xs);
    border-radius: 999px;
    background: rgb(var(--v-theme-surface));
    box-shadow: 0 1px 4px var(--oserp-border);
}

.mail-row:hover .mail-row__quick {
    display: flex;
}

.mail-row__star {
    opacity: 0;
}

.mail-row:hover .mail-row__star,
.mail-row__star--on {
    opacity: 1;
}

/* ---------- Lesebereich ---------- */
.mail__reader {
    display: flex;
    flex-direction: column;
}

.mail__content {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-lg);
    overflow-y: auto;
}

.mail__subject {
    margin: 0;
    font-size: 1.25rem;
    font-weight: 600;
    line-height: 1.3;
    overflow-wrap: anywhere;
}

.mail__sender {
    display: flex;
    align-items: flex-start;
    gap: var(--oserp-gap);
}

.mail__sender-text {
    flex: 1;
    min-width: 0;
    overflow-wrap: anywhere;
}

.mail__sender-side {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
    gap: var(--oserp-gap-xs);
    flex: 0 0 auto;
}

.mail__address {
    margin-left: var(--oserp-gap-xs);
}

.mail__sender-text > .mail__address,
.mail__sender-side > .mail__address {
    margin-left: 0;
}

.mail__attachments {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
}

/* Scan-Knopf am Anhang: sitzt am rechten Rand der Pille */
.mail__scan {
    margin-left: var(--oserp-gap-xs);
    margin-right: calc(-1 * var(--oserp-gap-sm));
}

.mail__paper {
    border: 1px solid var(--oserp-border-soft);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-paper);
    color: var(--oserp-paper-ink);
    overflow: hidden;
}

.mail__dialoghead {
    display: flex;
    align-items: center;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    background: var(--oserp-section-head-bg);
}

.mail__shortcut {
    display: flex;
    justify-content: space-between;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xs) 0;
    border-bottom: 1px solid var(--oserp-border-soft);
}

.mail__shortcut kbd {
    display: inline-block;
    min-width: 28px;
    margin-right: var(--oserp-gap-xs);
    padding: 1px 6px;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius-sm);
    background: var(--oserp-surface-soft);
    font-family: inherit;
    font-size: 0.8125rem;
    text-align: center;
}

/* ---------- Schmale Geräte: eine Spalte ---------- */
@media (max-width: 1279px) {
    .mail {
        grid-template-columns: 1fr;
    }

    .mail > * {
        display: none;
        border-right: 0;
    }

    .mail--folders > .mail__folders,
    .mail--list > .mail__list,
    .mail--reader > .mail__reader {
        display: flex;
    }
}
</style>
