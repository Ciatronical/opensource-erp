// src/core/composables/usePhoneHolidays.js
//
// Gemeinsames für Firmenkonfiguration → Telefon rund um die Feiertage.
//
// Signal: Ändern sich die Feiertage (Tag ein- oder ausgeschaltet, eigener Tag
// gespeichert oder gelöscht), erhöht der Feiertags-Baustein den Zähler. Die
// Weiterleitung beobachtet ihn und lädt sich neu, weil „gilt gerade" und
// „heute ist Feiertag" davon abhängen.
//
// Namen: Mitgelieferte Feiertage tragen einen festen Schlüssel und heißen in
// der Sprache der Oberfläche; eigene Tage der Firma heißen, wie sie angelegt
// wurden.

import { ref } from 'vue'
import { useI18n } from 'vue-i18n'

const version = ref(0)

export function usePhoneHolidays() {
    const { t, te } = useI18n()

    /** Nach jeder gespeicherten Änderung aufrufen */
    const changed = () => { version.value++ }

    /** Name eines Feiertags: über den Schlüssel übersetzt, sonst im Wortlaut der Datenbank */
    const holidayName = (name, key) => (key && te(`ConfigView.phoneHolidays.names.${key}`) ? t(`ConfigView.phoneHolidays.names.${key}`) : name)

    /**
     * Name des heutigen Feiertags, wie getHolidays (today, today_key) und
     * getPhoneForwardings (holiday_today, holiday_today_key) ihn liefern.
     * Fallen mehrere Feiertage auf heute, nennt die Datenbank alle in einem
     * Text („A / B") — der bleibt dann im Wortlaut stehen.
     */
    const todayName = (name, key) => (name && !name.includes(' / ') ? holidayName(name, key) : name)

    return { version, changed, holidayName, todayName }
}
