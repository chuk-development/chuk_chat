/*
 * The registry for the host's runtime config (bridge command setConfig,
 * src/bridge/host.ts): `window.__officeConfig.apply(config)`.
 *
 *   syncUrl       -> setSyncConfig (open documents reconnect to the new server,
 *                    documents made offline register there)
 *   assetBaseUrl  -> the on-demand WASM loader (src/bridge/modules.ts)
 *   features      -> kept for the shell (hostConfig store)
 *
 * Installed once at start (main.tsx); a config the host sent before that
 * (window.__chukOfficeHostConfig) is applied at once.
 */
import { setModuleBase } from '@/bridge/modules'
import type { HostConfig } from '@/bridge/protocol'

import { setSyncConfig } from './sync'

interface ConfigWindow {
  __chukOfficeHostConfig?: HostConfig
  __officeConfig?: { apply?: (config: HostConfig) => unknown }
}

let last: { syncUrl?: string; assetBaseUrl?: string } = {}

/** Applies a host config: only what changed since the last call. */
export function applyHostConfig(c: HostConfig): void {
  if (c.syncUrl && c.syncUrl !== last.syncUrl) {
    if (!/^wss?:\/\//.test(c.syncUrl)) throw new Error('syncUrl: ws:// oder wss:// erwartet')
    setSyncConfig({ syncUrl: c.syncUrl })
  }
  if (c.assetBaseUrl && c.assetBaseUrl !== last.assetBaseUrl) setModuleBase(c.assetBaseUrl)
  last = { syncUrl: c.syncUrl ?? last.syncUrl, assetBaseUrl: c.assetBaseUrl ?? last.assetBaseUrl }
}

export function installConfigRegistry(w: Window = window): void {
  const cw = w as Window & ConfigWindow
  cw.__officeConfig = { apply: applyHostConfig }
  if (cw.__chukOfficeHostConfig) applyHostConfig(cw.__chukOfficeHostConfig)
}

/** Tests: forget what was applied. */
export function resetHostConfig(): void {
  last = {}
}
