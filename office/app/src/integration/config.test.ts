import { afterEach, describe, expect, it, vi } from 'vitest'

const setSyncConfig = vi.fn()
vi.mock('./sync', () => ({ setSyncConfig: (c: unknown) => setSyncConfig(c) }))

import { DEFAULT_ASSET_BASE, moduleBase, setModuleBase } from '@/bridge/modules'

import { applyHostConfig, installConfigRegistry, resetHostConfig } from './config'

afterEach(() => {
  setSyncConfig.mockReset()
  resetHostConfig()
  setModuleBase(DEFAULT_ASSET_BASE)
})

describe('host config registry (window.__officeConfig)', () => {
  it('moves the sync server and the module base URL', () => {
    applyHostConfig({ syncUrl: 'wss://sync.example', assetBaseUrl: 'https://cdn.example/assets/' })
    expect(setSyncConfig).toHaveBeenCalledWith({ syncUrl: 'wss://sync.example' })
    expect(moduleBase()).toBe('https://cdn.example/assets/')
    // Same URL again: no reconnect.
    applyHostConfig({ syncUrl: 'wss://sync.example', features: { ai: true } })
    expect(setSyncConfig).toHaveBeenCalledTimes(1)
  })

  it('refuses a sync URL that is not ws(s)', () => {
    expect(() => applyHostConfig({ syncUrl: 'http://x.example' })).toThrow('wss://')
  })

  it('installs on the window and applies a config the host sent before', () => {
    const w = { __chukOfficeHostConfig: { syncUrl: 'ws://127.0.0.1:9000' } } as unknown as Window & { __officeConfig?: { apply: (c: unknown) => void } }
    installConfigRegistry(w)
    expect(setSyncConfig).toHaveBeenCalledWith({ syncUrl: 'ws://127.0.0.1:9000' })
    w.__officeConfig!.apply({ syncUrl: 'ws://127.0.0.1:9001' })
    expect(setSyncConfig).toHaveBeenLastCalledWith({ syncUrl: 'ws://127.0.0.1:9001' })
  })
})
