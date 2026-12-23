// Bundled for the browser test: exposes the public API on window.
import * as sync from '../../src/index';
(globalThis as unknown as { officeSync: typeof sync }).officeSync = sync;
