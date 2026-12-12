// On-disk marker for install-level analytics state.
//
// The app has no runtime state store, so the one thing that must survive a
// restart -- the fact that this install was already observed -- lives in a
// small JSON file under the app's own data directory. Every operation swallows
// its errors: a read-only disk must not stop the app from starting.

import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

// `<app>/data/analytics-install.json`, resolved from this file so the path does
// not depend on the working directory. `data/` is git-ignored.
export const DEFAULT_MARKER_PATH = fileURLToPath(
  new URL('../../data/analytics-install.json', import.meta.url)
);

/**
 * Reads, claims and updates one marker file.
 *
 * `claim` uses the exclusive-create flag, so two processes starting at the same
 * moment cannot both emit the first-run event: exactly one write wins and the
 * other sees the file already present.
 */
export function createFileInstallStore(filePath = DEFAULT_MARKER_PATH) {
  function serialize(marker) {
    return `${JSON.stringify(marker)}\n`;
  }

  return {
    read() {
      try {
        const parsed = JSON.parse(readFileSync(filePath, 'utf8'));
        return parsed && typeof parsed === 'object' ? parsed : null;
      } catch {
        return null;
      }
    },

    /**
     * Writes the marker only when no readable marker exists yet.
     *
     * A file that exists but cannot be parsed is treated as absent and
     * rewritten, so one corrupt write does not disable the install event for
     * good.
     */
    claim(marker) {
      try {
        mkdirSync(dirname(filePath), { recursive: true });
        writeFileSync(filePath, serialize(marker), { flag: 'wx' });
        return true;
      } catch (error) {
        if (error?.code !== 'EEXIST' || this.read()) return false;

        return this.update(marker);
      }
    },

    update(marker) {
      try {
        mkdirSync(dirname(filePath), { recursive: true });
        writeFileSync(filePath, serialize(marker));
        return true;
      } catch {
        return false;
      }
    },

    /** Used only when the event could not be queued, so a later run can retry. */
    clear() {
      try {
        rmSync(filePath);
        return true;
      } catch {
        return false;
      }
    }
  };
}

/** In-memory store with the same contract, used by tests. */
export function createMemoryInstallStore(initial = null) {
  let marker = initial;

  return {
    read: () => marker,
    claim(next) {
      if (marker) return false;
      marker = next;
      return true;
    },
    update(next) {
      marker = next;
      return true;
    },
    clear() {
      marker = null;
      return true;
    }
  };
}
