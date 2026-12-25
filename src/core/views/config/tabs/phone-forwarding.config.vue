<!-- src/core/views/config/tabs/phone-forwarding.config.vue -->
<!--
    Firmenkonfiguration → Telefon: Leitungen und Weiterleitung aufs Handy.

    Oben steht je Leitung, wohin Anrufe gerade gehen und welche Telefone
    klingeln; ein Klick öffnet Telefone, Klingeldauer und Ansagetext der
    Leitung. Die Telefone zur Auswahl kommen aus den SIP-Zugängen
    (usePhoneSipAccounts), die Vorgabe aus dem Wählplan. Darunter die Regeln der
    Weiterleitung (Tage, Uhrzeit, Ziel). Was gilt, entscheidet die Datenbank —
    dieselbe Abfrage stellt die Telefonanlage bei jedem eingehenden Anruf,
    eine Änderung wirkt deshalb sofort.

    Je Leitung lässt sich ein Anrufbeantworter einschalten (Ansagetext, E-Mail
    für die Nachrichten); das Postfach legt der Server in der Telefonanlage an.
    Regeln mit „Feiertage" gelten zusätzlich an den Tagen, die unter Feiertage
    eingeschaltet sind (phone-holidays.config.vue); ändert sich dort etwas,
    lädt sich diese Ansicht über usePhoneHolidays neu — ebenso, wenn bei den
    SIP-Zugängen eine Leitung samt ihren Einstellungen gelöscht wurde
    (usePhoneSipAccounts).

    Ob die Telefonanlage die Regeln überhaupt abfragt, meldet
    getPhoneSystemStatus; fehlt die Einbindung oder ist sie nach einem Update
    veraltet, steht ein Hinweis mit dem Knopf „Jetzt einrichten" darüber. Der
    Dialog fragt nach Benutzer und Passwort für die Root-Rechte am Server, und
    setupPhoneSystem startet damit install/asterisk/weiterleitung-einrichten.sh.
-->
<template>
    <div class="phone-forwarding">
        <v-progress-linear v-if="loading" indeterminate color="primary" />

        <!-- Nichts geladen: kein „noch nichts eingerichtet" zeigen, das stimmte nicht -->
        <div v-else-if="loadError" class="phone-forwarding__empty" role="alert">
            <v-icon size="40">mdi-alert-circle-outline</v-icon>
            <p>{{ t('ConfigView.phoneForwarding.loadFailed') }}</p>
            <v-btn variant="tonal" prepend-icon="mdi-refresh" @click="retry">{{ t('ConfigView.retry') }}</v-btn>
        </div>

        <template v-else>
            <v-alert v-if="setupNeeded || setupOutdated || statusUnknown" :type="setupNeeded ? 'warning' : 'info'" variant="tonal" density="compact" class="phone-forwarding__notice">
                {{ setupNeeded ? t('ConfigView.phoneForwarding.setup.missing') : setupOutdated ? t('ConfigView.phoneForwarding.setup.outdated') : t('ConfigView.phoneForwarding.setup.unknown') }}
                <template v-if="setupNeeded || setupOutdated" #append>
                    <v-btn size="small" variant="text" @click="openSetup">{{ t('ConfigView.phoneForwarding.setup.run') }}</v-btn>
                </template>
            </v-alert>

            <!-- Jetzt gerade: je Leitung, wohin Anrufe gehen -->
            <div v-if="lineStates.length" class="phone-forwarding__now">
                <div class="phone-forwarding__now-label">
                    {{ t('ConfigView.phoneForwarding.now') }}
                    <v-chip v-if="holiday_today" size="small" variant="tonal" color="primary" prepend-icon="mdi-calendar-star" class="phone-forwarding__today">
                        {{ t('ConfigView.phoneHolidays.today', { name: todayName(holiday_today, holiday_today_key) }) }}
                    </v-chip>
                </div>
                <div class="phone-forwarding__lines">
                    <button
                        v-for="line in lineStates"
                        :key="line.name"
                        type="button"
                        class="phone-forwarding__line"
                        :class="{ 'phone-forwarding__line--forwarded': line.forwarding && !line.offline, 'phone-forwarding__line--offline': line.offline }"
                        :title="t('ConfigView.phoneForwarding.lineSettings')"
                        @click="openLine(line)"
                    >
                        <v-icon size="28">{{ line.forwarding && !line.offline ? 'mdi-cellphone' : 'mdi-deskphone' }}</v-icon>
                        <span class="phone-forwarding__line-text">
                            <span class="phone-forwarding__line-name">{{ line.name }}</span>
                            <span class="phone-forwarding__line-state">{{ line.state }}</span>
                            <span v-if="line.phones" class="phone-forwarding__line-state">
                                <v-icon size="x-small">mdi-deskphone</v-icon> {{ line.phones }}
                            </span>
                            <span v-else-if="line.silent" class="phone-forwarding__line-state phone-forwarding__line-state--warn">
                                <v-icon size="x-small">mdi-alert-outline</v-icon> {{ t('ConfigView.phoneForwarding.noPhones') }}
                            </span>
                            <span v-if="line.details" class="phone-forwarding__line-state">{{ line.details }}</span>
                            <span v-if="line.voicemail_problem" class="phone-forwarding__line-state phone-forwarding__line-state--warn">
                                <v-icon size="x-small">mdi-alert-outline</v-icon> {{ t('ConfigView.phoneForwarding.voicemail.notReady') }}
                            </span>
                        </span>
                        <v-icon size="small" class="phone-forwarding__line-edit">mdi-cog-outline</v-icon>
                    </button>
                </div>
            </div>

            <div v-if="!rules.length" class="phone-forwarding__empty">
                <v-icon size="40">mdi-phone-forward-outline</v-icon>
                <p>{{ t('ConfigView.phoneForwarding.empty') }}</p>
                <v-btn color="primary" variant="flat" prepend-icon="mdi-plus" @click="openDialog()">{{ t('ConfigView.phoneForwarding.add') }}</v-btn>
            </div>

            <template v-else>
                <div
                    v-for="rule in rules"
                    :key="rule.id"
                    class="phone-forwarding__row"
                    :class="{ 'phone-forwarding__row--off': !rule.active }"
                    role="button"
                    tabindex="0"
                    @click="openDialog(rule)"
                    @keydown.enter.self="openDialog(rule)"
                >
                    <div class="phone-forwarding__days" :aria-label="daysLabel(rule)">
                        <span
                            v-for="(name, index) in dayNames"
                            :key="index"
                            class="phone-forwarding__day"
                            :class="{ 'phone-forwarding__day--on': rule.weekdays.includes(index + 1) }"
                        >{{ name }}</span>
                        <span
                            class="phone-forwarding__day"
                            :class="{ 'phone-forwarding__day--on': rule.holidays }"
                            :title="t('ConfigView.phoneForwarding.holidays')"
                            :aria-label="t('ConfigView.phoneForwarding.holidays')"
                        ><v-icon size="small">mdi-calendar-star</v-icon></span>
                    </div>
                    <div class="phone-forwarding__text">
                        <div class="phone-forwarding__name">{{ rule.description || t('ConfigView.phoneForwarding.toNumber', { number: rule.target_number }) }}</div>
                        <div class="phone-forwarding__summary">{{ summaryOf(rule) }}</div>
                    </div>
                    <div class="phone-forwarding__chips">
                        <v-chip v-if="rule.active_now" size="small" color="success" variant="tonal" prepend-icon="mdi-phone-forward-outline">
                            {{ t('ConfigView.phoneForwarding.activeNow') }}
                        </v-chip>
                        <v-chip v-if="rule.valid_from || rule.valid_until" size="small" variant="tonal" prepend-icon="mdi-calendar-range">
                            {{ isExpired(rule) ? t('ConfigView.phoneForwarding.expired') : rangeOf(rule) }}
                        </v-chip>
                    </div>
                    <div class="phone-forwarding__actions" @click.stop>
                        <v-switch
                            :model-value="rule.active"
                            :aria-label="t('ConfigView.phoneForwarding.switchLabel')"
                            color="primary"
                            density="compact"
                            hide-details
                            inset
                            @update:model-value="value => toggle(rule, value)"
                        />
                        <v-btn icon="mdi-pencil-outline" variant="text" size="small" :title="t('ConfigView.phoneForwarding.edit')" @click="openDialog(rule)" />
                        <v-btn icon="mdi-delete-outline" variant="text" size="small" color="error" :title="t('delete')" @click="remove(rule)" />
                    </div>
                </div>
                <div class="phone-forwarding__foot">
                    <v-btn color="primary" variant="tonal" prepend-icon="mdi-plus" @click="openDialog()">{{ t('ConfigView.phoneForwarding.add') }}</v-btn>
                </div>
            </template>
        </template>

        <v-dialog v-model="lineOpen" max-width="620" scrollable>
            <v-card v-if="lineForm" prepend-icon="mdi-deskphone" :title="t('ConfigView.phoneForwarding.lineTitle', { name: lineForm.line })">
                <v-card-text class="phone-forwarding__form">
                    <v-alert v-if="lineForm.offline" type="warning" variant="tonal" density="compact">
                        {{ t('ConfigView.phoneForwarding.lineOffline') }}
                    </v-alert>
                    <!-- Welche Telefone klingeln -->
                    <div>
                        <div class="phone-forwarding__label">{{ t('ConfigView.phoneForwarding.devices') }}</div>
                        <div v-if="deviceOptions.length" class="phone-forwarding__devices">
                            <button
                                v-for="device in deviceOptions"
                                :key="device.name"
                                type="button"
                                class="phone-forwarding__device"
                                :class="{ 'phone-forwarding__device--on': lineForm.devices.includes(device.name) }"
                                :aria-pressed="lineForm.devices.includes(device.name)"
                                :title="device.missing ? t('ConfigView.phoneForwarding.deviceMissing') : ''"
                                @click="toggleDevice(device.name)"
                            >
                                <v-icon size="small">{{ lineForm.devices.includes(device.name) ? 'mdi-checkbox-marked' : 'mdi-checkbox-blank-outline' }}</v-icon>
                                <span class="phone-forwarding__device-name">{{ device.name }}</span>
                                <v-icon v-if="device.missing" size="small" color="warning">mdi-alert-outline</v-icon>
                                <span
                                    v-else-if="device.online !== null"
                                    class="phone-forwarding__dot"
                                    :class="{ 'phone-forwarding__dot--on': device.online }"
                                    :title="t(`ConfigView.phoneSip.phone.${device.online ? 'online' : 'offline'}`)"
                                />
                            </button>
                        </div>
                        <div class="phone-forwarding__hint">{{ devicesHint }}</div>
                    </div>

                    <v-text-field
                        v-model="lineForm.ring_seconds"
                        :label="t('ConfigView.phoneForwarding.ringSeconds')"
                        :hint="t('ConfigView.phoneForwarding.ringSecondsHint')"
                        :error-messages="lineErrors.ring ? [lineErrors.ring] : []"
                        persistent-hint
                        type="number"
                        min="5"
                        max="300"
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-timer-outline"
                        clearable
                        class="phone-forwarding__ring"
                    />

                    <!-- Anrufbeantworter -->
                    <div class="phone-forwarding__voicemail">
                        <div class="phone-forwarding__label">{{ t('ConfigView.phoneForwarding.voicemail.title') }}</div>

                        <!-- Eigener Anrufbeantworter im Wählplan: kein Schalter -->
                        <template v-if="lineForm.in_dialplan">
                            <div class="phone-forwarding__hint phone-forwarding__hint--lead">
                                <v-icon size="small">mdi-voicemail</v-icon>
                                {{ t('ConfigView.phoneForwarding.voicemail.inDialplan') }}
                            </div>
                        </template>

                        <template v-else>
                            <v-switch
                                :model-value="lineForm.voicemail"
                                :label="t('ConfigView.phoneForwarding.voicemail.switch')"
                                :disabled="!voicemailSwitchable && !lineForm.voicemail"
                                color="primary"
                                density="compact"
                                hide-details
                                inset
                                @update:model-value="setVoicemail"
                            />
                            <div class="phone-forwarding__hint">{{ t('ConfigView.phoneForwarding.voicemail.hint') }}</div>

                            <div v-if="!voicemailSwitchable && !lineForm.voicemail" class="phone-forwarding__hint">
                                <v-icon size="small">mdi-information-outline</v-icon>
                                {{ lineForm.offline ? t('ConfigView.phoneForwarding.voicemail.needsLine') : t('ConfigView.phoneForwarding.voicemail.needsStatus') }}
                                <v-btn v-if="setupNeeded" size="x-small" variant="text" @click="openSetup">{{ t('ConfigView.phoneForwarding.setup.run') }}</v-btn>
                            </div>

                            <!-- Was nicht stimmt, obwohl der Anrufbeantworter eingeschaltet ist -->
                            <v-alert v-if="lineForm.voicemail_problem" type="warning" variant="tonal" density="compact" class="phone-forwarding__problem">
                                {{ voicemailProblemText }}
                                <template v-if="lineForm.voicemail_problem === 'setup'" #append>
                                    <v-btn size="small" variant="text" @click="openSetup">{{ t('ConfigView.phoneForwarding.setup.run') }}</v-btn>
                                </template>
                            </v-alert>
                        </template>

                        <template v-if="lineForm.voicemail && !lineForm.in_dialplan">
                            <div v-if="lineForm.ring_seconds === '' || lineForm.ring_seconds === null" class="phone-forwarding__hint">
                                <v-icon size="small">mdi-timer-outline</v-icon>
                                {{ t('ConfigView.phoneForwarding.voicemail.defaultRing') }}
                            </div>
                            <div v-if="forwardingActive" class="phone-forwarding__hint">
                                <v-icon size="small">mdi-information-outline</v-icon>
                                {{ t('ConfigView.phoneForwarding.voicemail.mobileBox') }}
                            </div>
                        </template>

                        <!-- Ansagetext: bei eigenem Anrufbeantworter, eingeschaltetem Schalter oder wenn der Text sonst ungenutzt bliebe.
                             Ein zu langer gespeicherter Text zeigt sich immer: Er verhindert das Speichern und muss sich kürzen lassen. -->
                        <div v-if="lineForm.in_dialplan || lineForm.voicemail || lineForm.no_announcement || lineForm.announcement_too_long" class="phone-forwarding__field">
                            <v-textarea
                                v-model="lineForm.announcement"
                                :label="t('ConfigView.phoneForwarding.announcement')"
                                :hint="lineForm.voicemail ? t('ConfigView.phoneForwarding.voicemail.announcementHint') : t('ConfigView.phoneForwarding.announcementHint')"
                                :error-messages="announcementErrors"
                                :counter="ANNOUNCEMENT_MAX"
                                :maxlength="ANNOUNCEMENT_MAX"
                                persistent-hint
                                rows="5"
                                auto-grow
                                variant="outlined"
                                density="comfortable"
                                :clearable="!lineForm.voicemail"
                            />
                            <div v-if="lineForm.no_announcement && !lineForm.voicemail" class="phone-forwarding__hint">
                                <v-icon size="small">mdi-information-outline</v-icon>
                                {{ t('ConfigView.phoneForwarding.announcementUnused') }}
                            </div>
                        </div>

                        <div v-if="lineForm.voicemail && !lineForm.in_dialplan" class="phone-forwarding__field">
                            <v-text-field
                                v-model="lineForm.voicemail_email"
                                :label="t('ConfigView.phoneForwarding.voicemail.email')"
                                :hint="t('ConfigView.phoneForwarding.voicemail.emailHint')"
                                :error-messages="lineTouched && voicemailErrors.email ? [voicemailErrors.email] : []"
                                persistent-hint
                                type="email"
                                maxlength="120"
                                variant="outlined"
                                density="comfortable"
                                prepend-inner-icon="mdi-email-outline"
                            />
                        </div>
                    </div>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="lineOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" @click="saveLine">{{ t('save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <v-dialog v-model="dialogOpen" max-width="620" scrollable>
            <v-card v-if="form" prepend-icon="mdi-phone-forward-outline" :title="form.id ? t('ConfigView.phoneForwarding.edit') : t('ConfigView.phoneForwarding.add')">
                <v-card-text class="phone-forwarding__form">
                    <!-- Wohin -->
                    <v-text-field
                        v-model="form.target_number"
                        :label="t('ConfigView.phoneForwarding.number')"
                        :hint="t('ConfigView.phoneForwarding.numberHint')"
                        :error-messages="touched && errors.number ? [errors.number] : []"
                        persistent-hint
                        type="tel"
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-cellphone"
                        autofocus
                    />

                    <!-- Wann -->
                    <div role="group" aria-labelledby="phone-forwarding-days-label">
                        <div id="phone-forwarding-days-label" class="phone-forwarding__label">{{ t('ConfigView.phoneForwarding.days') }}</div>
                        <div class="phone-forwarding__day-picker">
                            <button
                                v-for="(name, index) in dayNames"
                                :key="index"
                                type="button"
                                class="phone-forwarding__day phone-forwarding__day--pick"
                                :class="{ 'phone-forwarding__day--on': form.weekdays.includes(index + 1) }"
                                :aria-pressed="form.weekdays.includes(index + 1)"
                                @click="toggleDay(index + 1)"
                            >{{ name }}</button>
                        </div>
                        <div class="phone-forwarding__holiday-row">
                            <button
                                type="button"
                                class="phone-forwarding__holiday"
                                :class="{ 'phone-forwarding__holiday--on': form.holidays }"
                                :aria-pressed="form.holidays"
                                @click="form.holidays = !form.holidays"
                            >
                                <v-icon size="small">mdi-calendar-star</v-icon>
                                {{ t('ConfigView.phoneForwarding.holidays') }}
                            </button>
                        </div>
                        <div v-if="form.holidays" class="phone-forwarding__hint">{{ t('ConfigView.phoneForwarding.holidaysHint') }}</div>
                        <div class="phone-forwarding__presets">
                            <v-btn v-for="preset in dayPresets" :key="preset.label" size="small" variant="text" @click="applyPreset(preset)">{{ preset.label }}</v-btn>
                        </div>
                        <div v-if="errors.days" class="phone-forwarding__error">{{ errors.days }}</div>
                    </div>

                    <div>
                        <v-switch v-model="form.all_day" :label="t('ConfigView.phoneForwarding.allDaySwitch')" color="primary" density="compact" hide-details inset />
                        <div v-if="!form.all_day" class="phone-forwarding__pair">
                            <v-text-field v-model="form.time_from" :label="t('ConfigView.phoneForwarding.from')" type="time" variant="outlined" density="comfortable" hide-details />
                            <v-text-field v-model="form.time_to" :label="t('ConfigView.phoneForwarding.to')" type="time" variant="outlined" density="comfortable" hide-details />
                        </div>
                        <div v-if="touched && errors.time" class="phone-forwarding__error">{{ errors.time }}</div>
                        <div v-else-if="isOvernight" class="phone-forwarding__hint">{{ t('ConfigView.phoneForwarding.overnight', { time: form.time_to }) }}</div>
                    </div>

                    <div>
                        <v-switch v-model="form.use_range" :label="t('ConfigView.phoneForwarding.range')" color="primary" density="compact" hide-details inset />
                        <div v-if="form.use_range" class="phone-forwarding__pair">
                            <v-text-field v-model="form.valid_from" :label="t('ConfigView.phoneForwarding.rangeFrom')" type="date" variant="outlined" density="comfortable" hide-details clearable />
                            <v-text-field v-model="form.valid_until" :label="t('ConfigView.phoneForwarding.rangeUntil')" type="date" variant="outlined" density="comfortable" hide-details clearable />
                        </div>
                        <div v-if="errors.range" class="phone-forwarding__error">{{ errors.range }}</div>
                    </div>

                    <!-- Wie -->
                    <div>
                        <div class="phone-forwarding__label">{{ t('ConfigView.phoneForwarding.how') }}</div>
                        <div class="phone-forwarding__modes" role="radiogroup">
                            <button
                                v-for="mode in MODES"
                                :key="mode.value"
                                type="button"
                                role="radio"
                                class="phone-forwarding__mode"
                                :class="{ 'phone-forwarding__mode--on': form.mode === mode.value }"
                                :aria-checked="form.mode === mode.value"
                                @click="form.mode = mode.value"
                            >
                                <v-icon>{{ mode.icon }}</v-icon>
                                <span class="phone-forwarding__mode-title">{{ t(`ConfigView.phoneForwarding.mode.${mode.value}.title`) }}</span>
                                <span class="phone-forwarding__mode-desc">{{ t(`ConfigView.phoneForwarding.mode.${mode.value}.desc`) }}</span>
                            </button>
                        </div>
                        <v-text-field
                            v-if="form.mode === 'no_answer'"
                            v-model.number="form.delay_seconds"
                            :label="t('ConfigView.phoneForwarding.delay')"
                            :error-messages="errors.delay ? [errors.delay] : []"
                            type="number"
                            min="5"
                            max="120"
                            variant="outlined"
                            density="comfortable"
                            class="phone-forwarding__delay"
                        />
                    </div>

                    <v-select
                        v-if="lineItems.length > 2"
                        v-model="form.line"
                        :items="lineItems"
                        :label="t('ConfigView.phoneForwarding.line')"
                        variant="outlined"
                        density="comfortable"
                        hide-details
                    />

                    <v-text-field
                        v-model="form.description"
                        :label="t('ConfigView.phoneForwarding.name')"
                        :placeholder="t('ConfigView.phoneForwarding.namePlaceholder')"
                        variant="outlined"
                        density="comfortable"
                        hide-details
                    />
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <v-btn @click="dialogOpen = false">{{ t('cancel') }}</v-btn>
                    <v-btn color="primary" variant="flat" :loading="saving" @click="save">{{ t('save') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>

        <!-- Einrichtung am Server: braucht Root-Rechte, deshalb Benutzer und Passwort -->
        <v-dialog v-model="setupOpen" max-width="620" scrollable :persistent="setupRunning">
            <v-card prepend-icon="mdi-shield-key-outline" :title="t('ConfigView.phoneForwarding.setup.title')">
                <v-card-text v-if="!setupResult" class="phone-forwarding__form">
                    <div class="phone-forwarding__hint phone-forwarding__hint--lead">{{ t('ConfigView.phoneForwarding.setup.text') }}</div>
                    <v-alert v-if="setupInsecure" type="warning" variant="tonal" density="compact">
                        {{ t('ConfigView.phoneForwarding.setup.insecure') }}
                    </v-alert>
                    <v-text-field
                        v-model="setupForm.username"
                        :label="t('ConfigView.phoneForwarding.setup.username')"
                        :hint="t('ConfigView.phoneForwarding.setup.usernameHint')"
                        persistent-hint
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-account-outline"
                        autocomplete="off"
                        autocapitalize="off"
                        spellcheck="false"
                        :disabled="setupRunning"
                    />
                    <v-text-field
                        v-model="setupForm.password"
                        type="password"
                        :label="t('ConfigView.phoneForwarding.setup.password')"
                        :hint="t('ConfigView.phoneForwarding.setup.passwordHint')"
                        persistent-hint
                        :error-messages="setupError"
                        variant="outlined"
                        density="comfortable"
                        prepend-inner-icon="mdi-lock-outline"
                        autocomplete="off"
                        :disabled="setupRunning"
                        @keyup.enter="runSetup"
                    />
                    <div>
                        <v-btn size="small" variant="text" prepend-icon="mdi-console" :disabled="setupRunning" @click="showSetup">{{ t('ConfigView.phoneForwarding.setup.show') }}</v-btn>
                    </div>
                </v-card-text>
                <v-card-text v-else class="phone-forwarding__form">
                    <v-alert :type="setupResult.done ? 'success' : 'error'" variant="tonal" density="compact">
                        {{ setupResult.done ? t('ConfigView.phoneForwarding.setup.done') : t('ConfigView.phoneForwarding.setup.failed') }}
                    </v-alert>
                    <pre v-if="setupResult.output" class="phone-forwarding__setup-output">{{ setupResult.output }}</pre>
                </v-card-text>
                <v-card-actions>
                    <v-spacer />
                    <template v-if="!setupResult">
                        <v-btn :disabled="setupRunning" @click="setupOpen = false">{{ t('cancel') }}</v-btn>
                        <v-btn color="primary" variant="flat" :loading="setupRunning" @click="runSetup">{{ t('ConfigView.phoneForwarding.setup.run') }}</v-btn>
                    </template>
                    <v-btn v-else color="primary" variant="flat" @click="setupOpen = false">{{ t('close') }}</v-btn>
                </v-card-actions>
            </v-card>
        </v-dialog>
    </div>
</template>

<script setup>
import { computed, onMounted, ref, watch } from 'vue'
import { useI18n } from 'vue-i18n'
import axios from 'axios'
import { useHelpPanel } from '@/core/composables/useHelpPanel.js'
import { usePhoneSipAccounts } from '@/core/composables/usePhoneSipAccounts.js'
import { usePhoneHolidays } from '@/core/composables/usePhoneHolidays.js'
import { oserpStore } from '@/core/stores/oserp.store.js'
import * as toasts from '@/core/utils/toasts.js'
import * as alerts from '@/core/utils/alerts.js'

const { t, te, locale } = useI18n()
const store = oserpStore()
const { zeigen: showHelp } = useHelpPanel()
const { accounts: sipAccounts, load: loadSipAccounts, linesVersion } = usePhoneSipAccounts()
const { version: holidaysVersion, todayName } = usePhoneHolidays()

const MODES = [
    { value: 'immediate', icon: 'mdi-cellphone' },
    { value: 'parallel', icon: 'mdi-phone-ring-outline' },
    { value: 'no_answer', icon: 'mdi-phone-clock' },
]
const ALL_DAYS = [1, 2, 3, 4, 5, 6, 7]
/** Wie beim Speichern (savePhoneLine): Ein längerer Text verdrängte in der Telefonanlage Telefone und Postfach */
const ANNOUNCEMENT_MAX = 600

const rules = ref([])
const lines = ref([])
const defaultNumber = ref('')
const defaultEmail = ref('')
/** Name des heutigen Feiertags, sonst null */
const holiday_today = ref(null)
/** Schlüssel des heutigen Feiertags zum Übersetzen; null bei eigenen Tagen der Firma */
const holiday_today_key = ref(null)
const status = ref(null)
const loading = ref(true)
/** Schon das erste Laden ist gescheitert: Hinweis mit „Erneut versuchen" statt der leeren Liste */
const loadError = ref(false)
let loadedOnce = false
const dialogOpen = ref(false)
const saving = ref(false)
const touched = ref(false)
const form = ref(null)
const lineOpen = ref(false)
const lineForm = ref(null)
const lineTouched = ref(false)
const setupOpen = ref(false)
const setupRunning = ref(false)
const setupForm = ref({ username: '', password: '' })
const setupError = ref('')
/** Ergebnis des Einrichtungsskripts: done und output; null, solange der Dialog noch fragt */
const setupResult = ref(null)
/** Ohne https ginge das Passwort unverschlüsselt durchs Netz (auf dem Server selbst aufgerufen ist das unbedenklich) */
const setupInsecure = window.location.protocol !== 'https:' && !['localhost', '127.0.0.1', '[::1]'].includes(window.location.hostname)

onMounted(async () => {
    loadStatus()
    loadSipAccounts()
    await load()
    loading.value = false
})

// Ein Feiertag wurde ein- oder ausgeschaltet, angelegt oder gelöscht, das Bundesland gespeichert:
// „gilt gerade" und „heute ist Feiertag" ändern sich
watch(holidaysVersion, load)
// Bei den SIP-Zugängen wurde eine Leitung samt Einstellungen und Postfach gelöscht
watch(linesVersion, () => {
    load()
    loadStatus()
})

async function call(action, data = {}) {
    const response = await axios.post('/api/oserp_config/', { action, ...data })
    if (!response.data.success) throw new Error(response.data.text)
    return response.data.payload || {}
}

async function load() {
    try {
        const payload = await call('getPhoneForwardings')
        rules.value = payload.rules || []
        lines.value = payload.lines || []
        defaultNumber.value = payload.default_number || ''
        defaultEmail.value = payload.default_email || ''
        holiday_today.value = payload.holiday_today || null
        holiday_today_key.value = payload.holiday_today_key || null
        loadedOnce = true
        loadError.value = false
    } catch (e) {
        console.error('Weiterleitungen laden fehlgeschlagen:', e)
        // Schon Geladenes bleibt stehen; nur ohne Daten tritt der Hinweis an die Stelle der Liste
        if (loadedOnce) toasts.error(t('ConfigView.phoneForwarding.loadFailed'))
        else loadError.value = true
    }
}

async function retry() {
    loading.value = true
    if (!status.value) loadStatus()
    await load()
    loading.value = false
}

/** Kann einige Sekunden dauern, wenn die Telefonanlage nicht antwortet — die Regeln warten nicht darauf */
async function loadStatus() {
    try {
        status.value = await call('getPhoneSystemStatus')
    } catch (e) {
        console.warn('Stand der Telefonanlage nicht ermittelbar:', e)
    }
}

// ── Anbindung der Telefonanlage ──────────────────────────────────────

const statusKnown = computed(() => !!status.value?.authenticated)
const statusUnknown = computed(() => !!status.value && !status.value.authenticated)
const connectedLines = computed(() => new Set((status.value?.connected_lines || []).map(name => name.toLowerCase())))
const announcementLines = computed(() => new Set((status.value?.announcement_lines || []).map(name => name.toLowerCase())))
/** Telefone aus den SIP-Zugängen, nach Name */
const sipPhones = computed(() => new Map(sipAccounts.value.filter(a => a.kind === 'phone').map(a => [a.name.toLowerCase(), a])))
/** In OpensourceERP angelegte Leitungen: nehmen Anrufe ohne eigenen Eintrag im Wählplan an */
const genericLines = computed(() => sipAccounts.value.filter(a => a.kind === 'line' && a.generic).map(a => a.name))

/** Einrichtung am Server fehlt — oder ist älter als die Leitungen, die inzwischen hier angelegt wurden */
const setupNeeded = computed(() => statusKnown.value
    && (!status.value.function_ready || !connectedLines.value.size || (genericLines.value.length > 0 && !status.value.generic_ready)))

/** Telefone, die der Wählplan für die Leitung vorgibt (gelten, solange hier keine gewählt sind) */
function dialplanDevices(name) {
    const entry = Object.entries(status.value?.line_devices || {}).find(([line]) => line.toLowerCase() === name.toLowerCase())
    return entry ? entry[1] : []
}

/** Die Einrichtung gibt es, aber sie ist älter als diese Version von OpensourceERP (meldet das Einrichtungsskript am Server) */
const setupOutdated = computed(() => !setupNeeded.value && status.value?.setup_pending === true)

function openSetup() {
    setupForm.value = { username: status.value?.setup_user || 'root', password: '' }
    setupError.value = ''
    setupResult.value = null
    setupOpen.value = true
}

/** Startet die Einrichtung am Server; das Passwort bleibt nur bis zur Antwort im Formular */
async function runSetup() {
    if (setupRunning.value) return
    const username = setupForm.value.username.trim()
    const password = setupForm.value.password
    if (!username || !password) {
        setupError.value = t('ConfigView.phoneForwarding.setup.required')
        return
    }
    setupRunning.value = true
    setupError.value = ''
    try {
        const result = await call('setupPhoneSystem', { username, password })
        setupForm.value.password = ''
        setupResult.value = result
        // Leitungen und Hinweise richten sich nach dem neuen Stand der Telefonanlage
        await Promise.all([loadStatus(), load()])
    } catch (e) {
        const key = `ConfigView.phoneForwarding.setup.errors.${e.message}`
        setupError.value = te(key) ? t(key) : t('ConfigView.phoneForwarding.setup.errors.unknown')
    } finally {
        setupRunning.value = false
    }
}

/** Der Befehl für alle, die das Skript lieber selbst am Server ausführen */
function showSetup() {
    setupOpen.value = false
    showHelp(t('ConfigView.phoneForwarding.setup.helpTitle'), t('ConfigView.phoneForwarding.setup.helpText'), {
        code: 'sudo ./install/asterisk/weiterleitung-einrichten.sh',
        nachtext: t('ConfigView.phoneForwarding.setup.helpAfter'),
    })
}

// ── Anzeige ──────────────────────────────────────────────────────────

/** Mo … So in der Sprache der Oberfläche (der 1.1.2024 war ein Montag) */
const dayNames = computed(() => {
    const format = new Intl.DateTimeFormat(locale.value, { weekday: 'short' })
    return ALL_DAYS.map(day => format.format(new Date(2024, 0, day)).replace(/\.$/, ''))
})

// Die ersten drei lassen „Feiertage" unberührt, die vierte schaltet sie dazu
const dayPresets = computed(() => [
    { label: `${dayNames.value[0]}–${dayNames.value[4]}`, days: [1, 2, 3, 4, 5] },
    { label: `${dayNames.value[5]}, ${dayNames.value[6]}`, days: [6, 7] },
    { label: `${dayNames.value[5]}, ${dayNames.value[6]} + ${t('ConfigView.phoneForwarding.holidays')}`, days: [6, 7], holidays: true },
    { label: t('ConfigView.phoneForwarding.everyDay'), days: ALL_DAYS },
])

function applyPreset(preset) {
    form.value.weekdays = [...preset.days]
    if (preset.holidays !== undefined) form.value.holidays = preset.holidays
}

/** Tage einer Regel als Text für Screenreader */
function daysLabel(rule) {
    const names = dayNames.value.filter((_, i) => rule.weekdays.includes(i + 1))
    if (rule.holidays) names.push(t('ConfigView.phoneForwarding.holidays'))
    return names.join(', ')
}

/** Wie eine Weiterleitung in einem Satzteil heißt: „geht an …", „klingelt auch auf …" */
function targetPhrase(forwarding) {
    const key = { parallel: 'alsoRings', no_answer: 'afterSeconds' }[forwarding.mode] || 'forwardedTo'
    return t(`ConfigView.phoneForwarding.${key}`, { number: forwarding.target_number, seconds: forwarding.delay_seconds })
}

/** Leitungen aus der Datenbank, dazu neu angelegte, auf denen noch kein Anruf kam */
const allLines = computed(() => {
    const known = new Set(lines.value.map(line => line.name.toLowerCase()))
    const added = genericLines.value
        .filter(name => !known.has(name.toLowerCase()))
        .map(name => ({ name, ring_seconds: null, announcement: null, devices: null, voicemail: false, voicemail_email: null, mailbox: null, forwarding: null }))
    return [...lines.value, ...added]
})

const lineStates = computed(() => allLines.value.map((line) => {
    const generic = genericLines.value.some(name => name.toLowerCase() === line.name.toLowerCase())
    const offline = statusKnown.value && !(generic ? status.value.generic_ready : connectedLines.value.has(line.name.toLowerCase()))
    const devices = line.devices?.length ? line.devices : dialplanDevices(line.name)
    const own_dialplan = announcementLines.value.has(line.name.toLowerCase())
    return {
        ...line,
        generic,
        offline,
        // Nur das Handy klingelt: die Telefone der Leitung bleiben still
        phones: line.forwarding?.mode === 'immediate' ? '' : devices.join(', '),
        // Eine neue Leitung ohne gewählte Telefone und ohne Weiterleitung erreicht niemanden
        silent: generic && !devices.length && !line.forwarding,
        state: offline
            ? t('ConfigView.phoneForwarding.notConnected')
            : line.forwarding ? targetPhrase(line.forwarding) : t('ConfigView.phoneForwarding.ringsHere'),
        // Was an der Leitung eigens eingestellt ist
        details: [
            line.ring_seconds ? t('ConfigView.phoneForwarding.ringsFor', { seconds: line.ring_seconds }) : '',
            line.voicemail ? t('ConfigView.phoneForwarding.voicemail.title') : line.announcement ? t('ConfigView.phoneForwarding.ownAnnouncement') : '',
        ].filter(Boolean).join(' · '),
        voicemail_problem: own_dialplan ? '' : voicemailProblem(line),
    }
}))

// ── Leitung: Telefone, Klingeldauer und Ansagetext ───────────────────

const lineErrors = computed(() => {
    const seconds = lineForm.value.ring_seconds
    const empty = seconds === null || seconds === ''
    return {
        ring: empty || (/^\d+$/.test(String(seconds)) && seconds >= 5 && seconds <= 300) ? '' : t('ConfigView.phoneForwarding.ringSecondsInvalid'),
        announcement: (lineForm.value.announcement || '').trim().length > ANNOUNCEMENT_MAX ? t('ConfigView.phoneForwarding.announcementTooLong', { max: ANNOUNCEMENT_MAX }) : '',
    }
})

/** Zu lang zeigt sich sofort, der fehlende Pflichttext erst nach dem Klick auf Speichern */
const announcementErrors = computed(() => [lineErrors.value.announcement, lineTouched.value ? voicemailErrors.value.announcement : ''].filter(Boolean))

// ── Anrufbeantworter ─────────────────────────────────────────────────

/**
 * Dieselbe Prüfung wie beim Speichern (savePhoneLine): Die Adresse steht
 * wörtlich in der Telefonanlage, deshalb sind nur Buchstaben ohne Umlaute,
 * Ziffern und . _ % + - erlaubt.
 */
const EMAIL_PATTERN = /^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,100}\.[A-Za-z]{2,24}$/

/** Was an einem eingeschalteten Anrufbeantworter nicht stimmt: '' (alles gut oder Stand unbekannt), 'setup' (Wählplan kennt ihn nicht) oder 'mailbox' */
function voicemailProblem(line) {
    if (!line.voicemail || !statusKnown.value) return ''
    if (!status.value.voicemail_ready) return 'setup'
    return line.mailbox && (status.value.mailboxes || []).includes(line.mailbox) ? '' : 'mailbox'
}

const voicemailSwitchable = computed(() => statusKnown.value && !lineForm.value.offline)

const voicemailProblemText = computed(() => {
    if (lineForm.value.voicemail_problem === 'mailbox') return t('ConfigView.phoneForwarding.voicemail.mailboxMissing')
    const problems = status.value?.voicemail_problems || []
    if (problems.includes('module')) return t('ConfigView.phoneForwarding.voicemail.moduleMissing')
    if (problems.includes('config')) return t('ConfigView.phoneForwarding.voicemail.configMissing')
    return t('ConfigView.phoneForwarding.voicemail.setupOutdated')
})

/** Pflichtangaben bei eingeschaltetem Anrufbeantworter; angezeigt erst nach dem Klick auf Speichern */
const voicemailErrors = computed(() => {
    const f = lineForm.value
    if (!f.voicemail || f.in_dialplan) return { announcement: '', email: '' }
    const email = (f.voicemail_email || '').trim()
    return {
        announcement: (f.announcement || '').trim() ? '' : t('ConfigView.phoneForwarding.voicemail.announcementRequired'),
        email: email && email.length <= 120 && EMAIL_PATTERN.test(email) ? '' : t('ConfigView.phoneForwarding.voicemail.emailInvalid'),
    }
})

/** Gibt es eine eingeschaltete Weiterleitung für diese Leitung (oder für alle)? */
const forwardingActive = computed(() => rules.value.some(rule => rule.active && (!rule.line || rule.line.toLowerCase() === lineForm.value.line.toLowerCase())))

/** Beim Einschalten leere Felder vorbelegen: Ansage mit Vorschlag, E-Mail mit der Firmenadresse. Vorhandenes bleibt. */
function setVoicemail(value) {
    const f = lineForm.value
    f.voicemail = !!value
    if (!f.voicemail) return
    if (!(f.announcement || '').trim()) {
        const company = (store.session?.company_config?.defaults?.company || '').trim()
        f.announcement = company
            ? t('ConfigView.phoneForwarding.voicemail.suggestion', { company })
            : t('ConfigView.phoneForwarding.voicemail.suggestionNoCompany')
    }
    if (!(f.voicemail_email || '').trim()) f.voicemail_email = defaultEmail.value
}

/** Zur Auswahl: alle Telefone der Telefonanlage, dazu gewählte und vorgegebene, die dort fehlen */
const deviceOptions = computed(() => {
    const f = lineForm.value
    const names = [...sipPhones.value.values()].map(a => a.name)
    for (const name of [...f.default_devices, ...f.devices]) {
        if (!names.some(known => known.toLowerCase() === name.toLowerCase())) names.push(name)
    }
    return names.map((name) => {
        const account = sipPhones.value.get(name.toLowerCase())
        return { name, online: account ? account.online : null, missing: !account && sipPhones.value.size > 0 }
    })
})

const devicesHint = computed(() => {
    const f = lineForm.value
    if (!deviceOptions.value.length) return t('ConfigView.phoneForwarding.devicesNone')
    if (f.devices.length) return t('ConfigView.phoneForwarding.devicesHint')
    if (f.default_devices.length) return t('ConfigView.phoneForwarding.devicesDefault', { phones: f.default_devices.join(', ') })
    // Eine neue Leitung hat keine Vorgabe im Wählplan
    return f.generic ? t('ConfigView.phoneForwarding.devicesEmpty') : t('ConfigView.phoneForwarding.devicesDialplan')
})

function toggleDevice(name) {
    const devices = lineForm.value.devices
    lineForm.value.devices = devices.includes(name) ? devices.filter(d => d !== name) : [...devices, name]
    lineForm.value.devices_touched = true
}

/** Was die Telefonanlage zu einer Leitung sagt (Eintrag aus lineStates) — keine Eingaben des Benutzers */
function lineFacts(line) {
    const own_dialplan = announcementLines.value.has(line.name.toLowerCase())
    // Eine Leitung mit eigenem Anrufbeantworter im Wählplan hat hier keinen Schalter
    const in_dialplan = statusKnown.value && own_dialplan
    return {
        default_devices: dialplanDevices(line.name),
        generic: line.generic,
        offline: line.offline,
        in_dialplan,
        voicemail_problem: in_dialplan ? '' : voicemailProblem(line),
        // Nur wenn die Telefonanlage geantwortet hat, ist bekannt, ob die Leitung den Text spricht
        no_announcement: statusKnown.value && !line.offline && !own_dialplan,
    }
}

function openLine(line) {
    const facts = lineFacts(line)
    lineForm.value = {
        line: line.name,
        ...facts,
        // Ohne eigene Auswahl ist angekreuzt, was der Wählplan vorgibt
        devices: [...(line.devices?.length ? line.devices : facts.default_devices)],
        devices_stored: !!line.devices?.length,
        devices_touched: false,
        ring_seconds: line.ring_seconds ?? '',
        announcement: line.announcement || '',
        // Gilt, solange der Dialog offen ist: Das Feld soll beim Kürzen nicht wieder verschwinden
        announcement_too_long: (line.announcement || '').trim().length > ANNOUNCEMENT_MAX,
        voicemail: !facts.in_dialplan && !!line.voicemail,
        voicemail_email: line.voicemail_email || '',
    }
    lineTouched.value = false
    lineOpen.value = true
}

// Der Stand der Telefonanlage trifft oft erst ein, wenn der Dialog schon offen ist: Was von ihm
// abhängt, zieht nach — was der Benutzer eingegeben hat, bleibt.
watch(lineStates, (states) => {
    const f = lineForm.value
    if (!lineOpen.value || !f) return
    const line = states.find(state => state.name === f.line)
    if (!line) return
    const facts = lineFacts(line)
    // Nichts gespeichert und nichts angekreuzt: die Vorgabe des Wählplans zeigen, sobald sie bekannt ist
    if (!f.devices_stored && !f.devices_touched) f.devices = [...facts.default_devices]
    if (facts.in_dialplan) f.voicemail = false
    Object.assign(f, facts)
})

async function saveLine() {
    lineTouched.value = true
    if (saving.value || Object.values(lineErrors.value).some(Boolean) || Object.values(voicemailErrors.value).some(Boolean)) return
    saving.value = true
    try {
        const f = lineForm.value
        // Unveränderte Vorgabe des Wählplans nicht festschreiben: sie gilt weiter, auch wenn der Wählplan sich ändert
        const untouched = !f.devices_stored && f.devices.length === f.default_devices.length && f.default_devices.every(name => f.devices.includes(name))
        const result = await call('savePhoneLine', {
            line: f.line,
            ring_seconds: f.ring_seconds ?? '',
            announcement: (f.announcement || '').trim(),
            devices: untouched ? [] : f.devices,
            voicemail: !!f.voicemail,
            voicemail_email: (f.voicemail_email || '').trim() || null,
        })
        // Das Postfach liegt jetzt in der Telefonanlage: auch ihren Stand neu lesen
        await load()
        loadStatus()
        lineOpen.value = false
        const warning = result.warning
        if (warning && te(`ConfigView.phoneForwarding.voicemail.warnings.${warning}`)) toasts.warning(t(`ConfigView.phoneForwarding.voicemail.warnings.${warning}`))
        else toasts.success(t('ConfigView.phoneForwarding.lineSaved'))
    } catch (e) {
        console.error('Leitung speichern fehlgeschlagen:', e)
        // Der Code der API (Error.message) bestimmt den Text; der Dialog bleibt offen
        toasts.error(te(`ConfigView.phoneForwarding.voicemail.errors.${e?.message}`) ? t(`ConfigView.phoneForwarding.voicemail.errors.${e.message}`) : t('ConfigView.phoneForwarding.saveFailed'))
    } finally {
        saving.value = false
    }
}

function summaryOf(rule) {
    const time = rule.time_from && rule.time_to && rule.time_from !== rule.time_to
        ? `${rule.time_from}–${rule.time_to}`
        : t('ConfigView.phoneForwarding.allDay')
    return [time, rule.line || t('ConfigView.phoneForwarding.allLines'), targetPhrase(rule)].join(' · ')
}

/** JJJJ-MM-TT als Datum der Oberfläche, ohne Zeitzonenversatz */
function formatDay(day) {
    const [year, month, date] = day.split('-').map(Number)
    return new Intl.DateTimeFormat(locale.value, { day: '2-digit', month: '2-digit', year: 'numeric' }).format(new Date(year, month - 1, date))
}

function rangeOf(rule) {
    if (rule.valid_from && rule.valid_until) return `${formatDay(rule.valid_from)} – ${formatDay(rule.valid_until)}`
    return rule.valid_from
        ? t('ConfigView.phoneForwarding.rangeFromDay', { day: formatDay(rule.valid_from) })
        : t('ConfigView.phoneForwarding.rangeUntilDay', { day: formatDay(rule.valid_until) })
}

function isExpired(rule) {
    const now = new Date()
    const today = [now.getFullYear(), String(now.getMonth() + 1).padStart(2, '0'), String(now.getDate()).padStart(2, '0')].join('-')
    return !!rule.valid_until && rule.valid_until < today
}

// ── Dialog ───────────────────────────────────────────────────────────

const lineItems = computed(() => [
    { value: '', title: t('ConfigView.phoneForwarding.allLines') },
    ...allLines.value.map(line => ({ value: line.name, title: line.name })),
])

const isOvernight = computed(() => !form.value.all_day && !!form.value.time_from && !!form.value.time_to && form.value.time_from > form.value.time_to)

const errors = computed(() => {
    const f = form.value
    const digits = (f.target_number.match(/\d/g) || []).length
    return {
        number: digits < 3 || !/^\+?[\d\s/().-]+$/.test(f.target_number.trim()) ? t('ConfigView.phoneForwarding.numberInvalid') : '',
        days: f.weekdays.length || f.holidays ? '' : t('ConfigView.phoneForwarding.daysRequired'),
        time: f.all_day || (f.time_from && f.time_to && f.time_from !== f.time_to) ? '' : t('ConfigView.phoneForwarding.timeRequired'),
        range: f.use_range && f.valid_from && f.valid_until && f.valid_from > f.valid_until ? t('ConfigView.phoneForwarding.rangeInvalid') : '',
        delay: f.mode !== 'no_answer' || (Number.isInteger(f.delay_seconds) && f.delay_seconds >= 5 && f.delay_seconds <= 120) ? '' : t('ConfigView.phoneForwarding.delayInvalid'),
    }
})

function openDialog(rule = null) {
    const allDay = !rule?.time_from || !rule?.time_to || rule.time_from === rule.time_to
    form.value = {
        id: rule?.id || null,
        description: rule?.description || '',
        line: rule?.line || '',
        weekdays: [...(rule?.weekdays || ALL_DAYS)],
        holidays: !!rule?.holidays,
        // Neue Regel: Zeitfenster vorbelegt, damit ein vorschnelles Speichern nicht rund um die Uhr umleitet
        all_day: rule ? allDay : false,
        time_from: allDay ? '18:00' : rule.time_from,
        time_to: allDay ? '07:00' : rule.time_to,
        use_range: !!(rule?.valid_from || rule?.valid_until),
        valid_from: rule?.valid_from || '',
        valid_until: rule?.valid_until || '',
        target_number: rule?.target_number || defaultNumber.value,
        mode: rule?.mode || 'immediate',
        delay_seconds: rule?.delay_seconds || 20,
        active: rule ? rule.active : true,
    }
    touched.value = false
    dialogOpen.value = true
}

function toggleDay(day) {
    const days = form.value.weekdays
    form.value.weekdays = days.includes(day) ? days.filter(d => d !== day) : [...days, day].sort()
}

/** Formular → Regel, wie die Datenbank sie speichert */
function ruleOf(f) {
    return {
        id: f.id,
        description: f.description.trim(),
        line: f.line,
        weekdays: f.weekdays,
        holidays: f.holidays,
        time_from: f.all_day ? '' : f.time_from,
        time_to: f.all_day ? '' : f.time_to,
        valid_from: f.use_range ? f.valid_from || '' : '',
        valid_until: f.use_range ? f.valid_until || '' : '',
        target_number: f.target_number.trim(),
        mode: f.mode,
        delay_seconds: f.mode === 'no_answer' ? f.delay_seconds : 20,
        active: f.active,
    }
}

async function save() {
    touched.value = true
    if (saving.value || Object.values(errors.value).some(Boolean)) return
    saving.value = true
    try {
        await call('savePhoneForwarding', ruleOf(form.value))
        await load()
        dialogOpen.value = false
        toasts.success(t('ConfigView.phoneForwarding.saved'))
    } catch (e) {
        console.error('Weiterleitung speichern fehlgeschlagen:', e)
        toasts.error(t('ConfigView.phoneForwarding.saveFailed'))
    } finally {
        saving.value = false
    }
}

async function toggle(rule, active) {
    try {
        await call('savePhoneForwarding', { ...rule, active: !!active })
    } catch (e) {
        console.error('Weiterleitung umschalten fehlgeschlagen:', e)
        toasts.error(t('ConfigView.phoneForwarding.saveFailed'))
    }
    await load()
}

async function remove(rule) {
    const answer = await alerts.question(
        t('ConfigView.phoneForwarding.deleteConfirm', { name: rule.description || rule.target_number }),
        t('ConfigView.phoneForwarding.deleteTitle'),
        t('delete'),
        t('cancel')
    )
    if (!answer.isConfirmed) return
    try {
        await call('deletePhoneForwarding', { id: rule.id })
        await load()
        toasts.success(t('ConfigView.phoneForwarding.deleted'))
    } catch (e) {
        console.error('Weiterleitung löschen fehlgeschlagen:', e)
        toasts.error(t('ConfigView.phoneForwarding.deleteFailed'))
    }
}
</script>

<style scoped>
.phone-forwarding__notice {
    margin: var(--oserp-gap) var(--oserp-gap-lg);
}

/* ── Jetzt gerade ── */
.phone-forwarding__now {
    padding: var(--oserp-gap) var(--oserp-gap-lg) var(--oserp-gap-lg);
    border-bottom: 1px solid var(--oserp-border-soft);
}

.phone-forwarding__now-label,
.phone-forwarding__label {
    margin-bottom: var(--oserp-gap-sm);
    font-size: 0.8125rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
}

.phone-forwarding__lines {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap);
}

.phone-forwarding__line {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap);
    min-width: 13rem;
    padding: var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: none;
    font: inherit;
    text-align: left;
    color: var(--oserp-text-muted);
    cursor: pointer;
}

.phone-forwarding__line:hover,
.phone-forwarding__line:focus-visible {
    border-color: var(--oserp-primary);
}

.phone-forwarding__line-text {
    display: flex;
    flex: 1 1 auto;
    flex-direction: column;
}

.phone-forwarding__line-edit {
    align-self: flex-start;
    opacity: 0.5;
}

.phone-forwarding__ring {
    max-width: 22rem;
}

.phone-forwarding__line--forwarded {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
    color: var(--oserp-primary-strong);
}

.phone-forwarding__line--offline {
    border-style: dashed;
    opacity: 0.7;
}

.phone-forwarding__line-name {
    font-weight: 600;
    color: rgb(var(--v-theme-on-surface));
}

.phone-forwarding__line-state {
    font-size: 0.8125rem;
}

.phone-forwarding__line-state--warn {
    color: rgb(var(--v-theme-warning));
}

.phone-forwarding__today {
    margin-left: var(--oserp-gap-sm);
}

/* ── Telefone der Leitung ── */
.phone-forwarding__devices {
    display: flex;
    flex-wrap: wrap;
    gap: var(--oserp-gap-sm);
}

.phone-forwarding__device {
    display: inline-flex;
    align-items: center;
    gap: var(--oserp-gap-sm);
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: none;
    font: inherit;
    color: inherit;
    cursor: pointer;
}

.phone-forwarding__device--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
}

.phone-forwarding__device--on .v-icon:first-child {
    color: var(--oserp-primary);
}

.phone-forwarding__device-name {
    font-weight: 500;
}

/* Angemeldet oder nicht */
.phone-forwarding__dot {
    width: 0.5rem;
    height: 0.5rem;
    border-radius: 50%;
    background: var(--oserp-border);
}

.phone-forwarding__dot--on {
    background: rgb(var(--v-theme-success));
}

/* ── Regeln ── */
.phone-forwarding__row {
    display: flex;
    align-items: center;
    gap: var(--oserp-gap-lg);
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    cursor: pointer;
}

.phone-forwarding__row + .phone-forwarding__row {
    border-top: 1px solid var(--oserp-border-soft);
}

.phone-forwarding__row:hover,
.phone-forwarding__row:focus-visible {
    background: var(--oserp-primary-faint);
}

.phone-forwarding__row--off .phone-forwarding__days,
.phone-forwarding__row--off .phone-forwarding__text {
    opacity: 0.5;
}

.phone-forwarding__days,
.phone-forwarding__day-picker {
    display: flex;
    flex: 0 0 auto;
    flex-wrap: wrap;
    gap: var(--oserp-gap-xs);
}

/* Eine breite Pille unter den Tageskreisen: gilt zusätzlich an Feiertagen */
.phone-forwarding__holiday-row {
    margin-top: var(--oserp-gap-sm);
}

.phone-forwarding__holiday {
    display: flex;
    align-items: center;
    justify-content: center;
    gap: var(--oserp-gap-sm);
    width: 100%;
    padding: var(--oserp-gap-sm) var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: 999px;
    background: none;
    font: inherit;
    font-weight: 600;
    color: var(--oserp-text-muted);
    cursor: pointer;
}

.phone-forwarding__holiday--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
}

.phone-forwarding__holiday:focus-visible,
.phone-forwarding__day--pick:focus-visible {
    outline: 2px solid var(--oserp-primary);
    outline-offset: 2px;
}

/* ── Anrufbeantworter im Leitungsdialog ── */
.phone-forwarding__voicemail {
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-sm);
}

.phone-forwarding__voicemail .phone-forwarding__hint,
.phone-forwarding__voicemail .phone-forwarding__label {
    margin: 0;
}

.phone-forwarding__hint--lead {
    font-size: 0.875rem;
}

/* Ausgabe des Einrichtungsskripts */
.phone-forwarding__setup-output {
    max-height: 20rem;
    margin: 0;
    padding: var(--oserp-gap);
    overflow: auto;
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    font-size: 0.75rem;
    line-height: 1.5;
    white-space: pre-wrap;
    overflow-wrap: anywhere;
}

.phone-forwarding__day {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 2rem;
    height: 2rem;
    border: 1px solid var(--oserp-border);
    border-radius: 50%;
    font-size: 0.75rem;
    font-weight: 600;
    color: var(--oserp-text-muted);
    background: none;
}

.phone-forwarding__day--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary);
    color: var(--oserp-on-primary);
}

.phone-forwarding__day--pick {
    width: 2.75rem;
    height: 2.75rem;
    font-size: 0.875rem;
    cursor: pointer;
}

.phone-forwarding__text {
    flex: 1 1 auto;
    min-width: 0;
}

.phone-forwarding__name {
    font-weight: 500;
}

.phone-forwarding__summary {
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-forwarding__chips {
    display: flex;
    flex-wrap: wrap;
    justify-content: flex-end;
    gap: var(--oserp-gap-xs);
}

.phone-forwarding__actions {
    display: flex;
    flex: 0 0 auto;
    align-items: center;
    gap: var(--oserp-gap-xs);
}

.phone-forwarding__foot {
    padding: var(--oserp-gap) var(--oserp-gap-lg);
    border-top: 1px solid var(--oserp-border-soft);
}

.phone-forwarding__empty {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: var(--oserp-gap);
    padding: var(--oserp-gap-xl);
    color: var(--oserp-text-muted);
}

.phone-forwarding__empty p {
    margin: 0;
}

/* ── Dialog ── */
.phone-forwarding__form {
    /* Platz für die Beschriftung im Rahmen des ersten Felds */
    padding-top: var(--oserp-gap) !important;
    display: flex;
    flex-direction: column;
    gap: var(--oserp-gap-lg);
}

.phone-forwarding__presets {
    margin-top: var(--oserp-gap-xs);
}

.phone-forwarding__pair {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: var(--oserp-gap);
    margin-top: var(--oserp-gap-sm);
}

.phone-forwarding__hint,
.phone-forwarding__error {
    margin-top: var(--oserp-gap-xs);
    font-size: 0.8125rem;
    color: var(--oserp-text-muted);
}

.phone-forwarding__error {
    color: rgb(var(--v-theme-error));
}

.phone-forwarding__modes {
    display: grid;
    grid-template-columns: repeat(3, 1fr);
    gap: var(--oserp-gap);
}

.phone-forwarding__mode {
    display: flex;
    flex-direction: column;
    align-items: flex-start;
    gap: var(--oserp-gap-xs);
    padding: var(--oserp-gap);
    border: 1px solid var(--oserp-border);
    border-radius: var(--oserp-radius);
    background: none;
    font: inherit;
    text-align: left;
    color: inherit;
    cursor: pointer;
}

.phone-forwarding__mode--on {
    border-color: var(--oserp-primary);
    background: var(--oserp-primary-faint);
    box-shadow: inset 0 0 0 1px var(--oserp-primary);
}

.phone-forwarding__mode--on .v-icon {
    color: var(--oserp-primary);
}

.phone-forwarding__mode-title {
    font-weight: 600;
}

.phone-forwarding__mode-desc {
    font-size: 0.8125rem;
    line-height: 1.35;
    color: var(--oserp-text-muted);
}

.phone-forwarding__delay {
    max-width: 16rem;
    margin-top: var(--oserp-gap);
}

@media (max-width: 600px) {
    .phone-forwarding__row {
        flex-wrap: wrap;
    }

    .phone-forwarding__text {
        flex-basis: 100%;
        order: 2;
    }

    .phone-forwarding__chips {
        order: 3;
        justify-content: flex-start;
    }

    .phone-forwarding__actions {
        margin-left: auto;
    }

    .phone-forwarding__modes {
        grid-template-columns: 1fr;
    }
}
</style>
