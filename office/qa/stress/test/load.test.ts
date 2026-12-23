import { expect, it } from 'vitest'
import { runLoad } from '../src/load'
import { quick } from './env'

it('load', async () => {
  const q = quick()
  const res = await runLoad(q ? { docs: 10, clients: 3, minutes: 0.5, workers: 2, label: 'load-quick' } : { docs: 50, clients: 5, minutes: 15, workers: 5, label: 'soak-50x5-15m' })
  console.log(JSON.stringify({ ...res, perMinute: res.perMinute.slice(-20), server: { ...res.server, metrics: undefined } }, null, 1))
  expect(res.server.crashes).toBe(0)
  expect(res.workerFatal).toEqual([])
  expect(res.unequalDocs).toBe(0)
  expect(Object.keys(res.integrity).filter((k) => k.startsWith('violation'))).toEqual([])
  expect(res.deliveries).toBeGreaterThan(res.expectedDeliveries * 0.95)
}, 3_600_000)
