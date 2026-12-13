// On-disk marker for install-level analytics state.
//
// The app has no runtime state store, so the one thing that must survive a
// restart -- the fact that this install was already observed -- lives in a
// small JSON file under the app's own data directory. Every operation swallows
// its errors: a read-only disk must not stop the app from starting.

import { accessSync, constants, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// `<app>/data`, resolved from this file so the path does not depend on the
// working directory. `data/` is git-ignored.
export const APP_DATA_DIR = fileURLToPath(new URL('../../data/', import.meta.url));

const MARKER_FILE = 'analytics-install.json';

/**
 * Picks the marker path.
 *
 * `ANALYTICS_INSTALL_STATE_DIR` wins, then `<app>/data`. A production image can
 * make `/app` read-only for the non-root user, so a directory that cannot be
 * created or written falls back to the app user's home directory. The fallback
 * keeps the install event measurable without a volume, but it lives in the
 * container layer: set the variable and mount it when installs must survive a
 * recreated container.
 */
export function resolveMarkerPath(env = process.env) {
  const configured =
    typeof env.ANALYTICS_INSTALL_STATE_DIR === 'string' ? env.ANALYTICS_INSTALL_STATE_DIR.trim() : '';
  const dir = configured || APP_DATA_DIR;

  try {
    mkdirSync(dir, { recursive: true });
    accessSync(dir, constants.W_OK);

    return join(dir, MARKER_FILE);
  } catch {
    return join(homedir(), '.slack-ai-app', MARKER_FILE);
  }
}

/**
 * Reads, claims and updates one marker file.
 *
 * `claim` uses the exclusive-create flag, so two processes starting at the same
 * moment cannot both emit the first-run event: exactly one write wins and the
 * other sees the file already present.
 */
export function createFileInstallStore(filePath) {
  // Resolved on first use, not at import: reading the module must not touch the
  // filesystem.
  let resolvedPath = filePath;

  function target() {
    if (resolvedPath === undefined) resolvedPath = resolveMarkerPath();

    return resolvedPath;
  }

  function serialize(marker) {
    return `${JSON.stringify(marker)}\n`;
  }

  return {
    read() {
      try {
        const parsed = JSON.parse(readFileSync(target(), 'utf8'));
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
        mkdirSync(dirname(target()), { recursive: true });
        writeFileSync(target(), serialize(marker), { flag: 'wx' });
        return true;
      } catch (error) {
        if (error?.code !== 'EEXIST' || this.read()) return false;

        return this.update(marker);
      }
    },

    update(marker) {
      try {
        mkdirSync(dirname(target()), { recursive: true });
        writeFileSync(target(), serialize(marker));
        return true;
      } catch {
        return false;
      }
    },

    /** Used only when the event could not be queued, so a later run can retry. */
    clear() {
      try {
        rmSync(target());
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
