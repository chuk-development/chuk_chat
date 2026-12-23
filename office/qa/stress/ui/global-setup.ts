// A real @office/server (fresh bundle) on a random port for the whole run.
import { MANY_CLIENTS_ENV, ServerProc } from '../src/server'

export default async function globalSetup() {
  const srv = new ServerProc('ui-chaos', MANY_CLIENTS_ENV)
  await srv.start()
  process.env.STRESS_UI_SERVER = `ws://127.0.0.1:${srv.port}`
  process.env.STRESS_UI_DATA = srv.dataDir
  process.env.STRESS_UI_SERVER_PID = String(srv.pid)
  return async () => {
    const crashed = srv.crashes.length
    await srv.close()
    if (crashed) console.log(`SERVER CRASHED ${crashed}x during the UI run`)
  }
}
