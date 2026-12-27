// src/core/views/config/tabs/publicHost.js

/** Endungen, die nur im eigenen Netz gelten */
const INTERN = /\.(local|localhost|localdomain|lan|home|box|intern|internal|corp|test|home\.arpa)$/i

/**
 * Rechnername aus der Adresse des Browsers, wenn er aus dem Internet erreichbar sein kann
 *
 * Nur https und ein vollständiger Name — keine IP-Adresse, kein „localhost“,
 * kein Name aus dem eigenen Netz. Ob der Server wirklich von außen erreichbar
 * ist, lässt sich im Browser nicht prüfen.
 *
 * @param {Location|URL} adresse window.location
 * @returns {string} Rechnername (mit Port, falls abweichend) oder ''
 */
export function oeffentlicherRechnername(adresse) {
    const name = adresse.hostname
    if (adresse.protocol !== 'https:' || !name.includes('.') || INTERN.test(name)) return ''
    if (/^[\d.]+$/.test(name) || name.includes(':')) return ''
    return adresse.host
}
