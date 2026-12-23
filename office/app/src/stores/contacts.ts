/*
 * Contact sources for the share dialog:
 *   host      people the host app (Chuk Chat) hands over (bridge setContacts)
 *   settings  people added under Einstellungen > Kontakte (this browser)
 *   shared    people seen in shared documents (owners and members)
 */
import { listSource, registerContactsSource, type Contact } from '@/integration/sharing'
import { createStore } from '@/lib/store'

import { indexStore, me } from './documents'
import { settingsStore, updateSettings } from './settings'

export const hostContacts = createStore<{ list: Contact[] }>({ list: [] })

export function setHostContacts(list: Contact[]) {
  hostContacts.set({ list: list.filter((c) => c && typeof c.id === 'string' && typeof c.name === 'string') })
}

export function addContact(c: Omit<Contact, 'id'> & { id?: string }) {
  const id = c.id ?? (c.email ? `mail:${c.email.toLowerCase()}` : `c-${Math.random().toString(36).slice(2, 10)}`)
  const list = settingsStore.get().contacts.filter((x) => x.id !== id)
  updateSettings({ contacts: [...list, { ...c, id }].sort((a, b) => a.name.localeCompare(b.name, 'de')) })
}

export function removeContact(id: string) {
  updateSettings({ contacts: settingsStore.get().contacts.filter((c) => c.id !== id) })
}

/** People from shared documents: owners of documents shared with me and members of mine. */
export function peopleFromDocs(): Contact[] {
  const meId = me().id
  const out = new Map<string, Contact>()
  for (const d of indexStore.get().docs) {
    if (d.owner.id !== meId && d.owner.id !== 'unknown') out.set(d.owner.id, { id: d.owner.id, name: d.owner.name, email: d.owner.email, color: d.owner.color })
    for (const m of d.members) if (m.person.id !== meId) out.set(m.person.id, { id: m.person.id, name: m.person.name, email: m.person.email, color: m.person.color, ...((m as { publicKey?: string }).publicKey ? { publicKey: (m as { publicKey?: string }).publicKey } : {}) })
  }
  return [...out.values()].sort((a, b) => a.name.localeCompare(b.name, 'de'))
}

let registered = false
export function registerDefaultContactSources() {
  if (registered) return
  registered = true
  registerContactsSource(listSource('host', 'Chuk Chat', () => hostContacts.get().list))
  registerContactsSource(listSource('settings', 'Kontakte', () => settingsStore.get().contacts))
  registerContactsSource(listSource('shared', 'Geteilte Dokumente', peopleFromDocs))
}
