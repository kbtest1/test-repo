// Provider-agnostic product analytics for the Slack AI assistant.
//
// Inert until ANALYTICS_API_KEY is set. Events go to any PostHog-compatible
// capture endpoint. Three rules hold here: nothing may throw into a Slack
// handler, only allow-listed properties leave the process, and a Slack user id
// never leaves raw. It is replaced by a salted hash (`user_key`), so the same
// person maps to the same value without the id being reversible.

import { createHmac, randomBytes } from 'node:crypto';
import { createFileInstallStore } from './installMarker.js';

const DEFAULT_HOST = 'https://us.i.posthog.com';
const MAX_STRING_LENGTH = 120;
const REQUEST_TIMEOUT_MS = 2000;
const USER_KEY_LENGTH = 32;

export const ANALYTICS_EVENTS = Object.freeze({
  FIRST_RUN: 'first_run',
  MESSAGE_RECEIVED: 'message_received',
  THREAD_CONTEXT_LOADED: 'thread_context_loaded',
  MODEL_COMPLETION_FINISHED: 'model_completion_finished',
  REPLY_POSTED: 'reply_posted',
  HANDLER_FAILED: 'handler_failed',
  ASK_AI_COMMAND_INVOKED: 'ask_ai_command_invoked'
});

// The team id, a salted user hash, coarse buckets, timings and outcomes are
// enough for funnels; free text and raw user ids are never on the list.
const ALLOWED_PROPERTY_KEYS = [
  'team_id',
  'user_key',
  'install_key',
  'day',
  'first_reply_day',
  'source',
  'outcome',
  'failed_step',
  'error_type',
  'duration_ms',
  'success',
  'thread_reply',
  'message_length_bucket',
  'response_length_bucket',
  'context_message_count'
];

/**
 * UTC calendar day of an instant, as `YYYY-MM-DD`.
 *
 * The day of an event is the day its step *started*, so a journey that crosses
 * midnight stays on its start day.
 */
export function utcDay(instant = Date.now()) {
  const date = instant instanceof Date ? instant : new Date(instant);

  if (Number.isNaN(date.getTime())) return undefined;

  return date.toISOString().slice(0, 10);
}

function idList(value) {
  return new Set(
    String(value ?? '')
      .split(',')
      .map((id) => id.trim())
      .filter(Boolean)
  );
}

/**
 * The single test-traffic rule: a configured test channel or test user is never
 * tracked. Every event, including the install event, goes through it.
 */
export function isTestTraffic({ channel, user } = {}, env = process.env) {
  if (channel && idList(env.ANALYTICS_TEST_CHANNEL_IDS).has(channel)) return true;
  if (user && idList(env.ANALYTICS_TEST_USER_IDS).has(user)) return true;

  return false;
}

/** Coarse length bucket, so exact message sizes never leave the process. */
export function bucketTextLength(text) {
  const length = typeof text === 'string' ? text.length : 0;

  if (length === 0) return 'empty';
  if (length <= 200) return '1-200';
  if (length <= 600) return '201-600';
  if (length <= 2000) return '601-2000';
  return '2001+';
}

/**
 * Stable, salted hash of a Slack user id. The same id and salt always produce
 * the same key, and the id cannot be recovered without the salt. Without a salt
 * there is no key at all, so no user-level identity is sent.
 */
export function hashUserKey(userId, salt) {
  if (!userId || !salt) return undefined;

  return createHmac('sha256', salt).update(String(userId)).digest('hex').slice(0, USER_KEY_LENGTH);
}

/** Drops unknown keys, non-scalar values and over-long strings. */
export function sanitizeProperties(properties = {}) {
  const clean = {};

  for (const key of ALLOWED_PROPERTY_KEYS) {
    const value = properties[key];

    if (typeof value === 'boolean' || (typeof value === 'number' && Number.isFinite(value))) {
      clean[key] = value;
    } else if (typeof value === 'string' && value.length > 0 && value.length <= MAX_STRING_LENGTH) {
      clean[key] = value;
    }
  }

  return clean;
}

/** Creates a client. Everything is injectable so tests run without a network. */
export function createAnalytics({
  env = process.env,
  fetchImpl,
  now = () => Date.now(),
  installStore = createFileInstallStore()
} = {}) {
  const transport = fetchImpl;

  // Resolved per call: dotenv may load .env after import, and tests change the
  // environment between cases.
  function resolveConfig() {
    const apiKey = typeof env.ANALYTICS_API_KEY === 'string' ? env.ANALYTICS_API_KEY.trim() : '';

    if (!apiKey) return null;

    const rawHost =
      typeof env.ANALYTICS_HOST === 'string' && env.ANALYTICS_HOST.trim()
        ? env.ANALYTICS_HOST.trim()
        : DEFAULT_HOST;

    let parsedHost;

    try {
      parsedHost = new URL(rawHost);
    } catch {
      return null;
    }

    // The key travels with every request, so plain HTTP is refused off-localhost.
    const isLocalHost = parsedHost.hostname === 'localhost' || parsedHost.hostname === '127.0.0.1';

    if (parsedHost.protocol !== 'https:' && !isLocalHost) return null;

    return { apiKey, host: rawHost.replace(/\/+$/, '') };
  }

  function isEnabled() {
    try {
      return resolveConfig() !== null;
    } catch {
      return false;
    }
  }

  // The install key is read from the marker once and kept: the marker only ever
  // gains a first-reply day, so the value cannot change while the app runs.
  let cachedInstallKey;
  let cachedInstallKeyLoaded = false;

  function currentInstallKey() {
    if (!cachedInstallKeyLoaded) {
      cachedInstallKeyLoaded = true;
      const marker = installStore.read();
      cachedInstallKey = marker?.install_id ? hashUserKey(marker.install_id, userSalt()) : undefined;
    }

    return cachedInstallKey;
  }

  function identify({ teamId, userId } = {}) {
    const salt = userSalt();
    const userKey = hashUserKey(userId, salt);
    const key = currentInstallKey();

    return {
      ...(teamId ? { team_id: teamId } : {}),
      ...(userKey ? { user_key: userKey } : {}),
      ...(key ? { install_key: key } : {})
    };
  }

  /** Sends one event; returns false when analytics is off or anything failed. */
  function capture(event, properties = {}) {
    try {
      if (!Object.values(ANALYTICS_EVENTS).includes(event)) return false;

      const config = resolveConfig();
      if (!config) return false;

      const clean = sanitizeProperties(properties);
      // Identity order: team plus person, the team, the install, then a shared
      // fallback. The install key keeps two team-less installs apart.
      const distinctId =
        clean.team_id && clean.user_key
          ? `${clean.team_id}:${clean.user_key}`
          : clean.team_id || clean.install_key || 'unknown-slack-identity';
      const send = transport ?? globalThis.fetch;

      if (typeof send !== 'function') return false;

      const sendOptions = {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          api_key: config.apiKey,
          event,
          distinct_id: distinctId,
          properties: clean,
          timestamp: new Date(now()).toISOString()
        })
      };

      if (typeof AbortSignal !== 'undefined' && typeof AbortSignal.timeout === 'function') {
        sendOptions.signal = AbortSignal.timeout(REQUEST_TIMEOUT_MS);
      }

      // Fire and forget: a slow or failing provider must never delay a reply.
      Promise.resolve()
        .then(() => send(`${config.host}/capture/`, sendOptions))
        .catch(() => {});

      return true;
    } catch {
      return false;
    }
  }

  function userSalt() {
    return typeof env.ANALYTICS_USER_SALT === 'string' ? env.ANALYTICS_USER_SALT.trim() : '';
  }

  /**
   * Emits `first_run` the first time the app starts with analytics enabled.
   *
   * The marker file is the dedupe rule: once claimed, a restart finds it and
   * emits nothing. The marker is written only when analytics is on, so an app
   * that starts without a key still gets its event when a key is added.
   *
   * Payload: `day`, `team_id` when known, `user_key` and `install_key` when the
   * salt allows. The install key hashes a random per-install id with the same
   * salt as `user_key`, so it groups an install without identifying anyone.
   */
  function recordFirstRun({ teamId, userId, channel } = {}) {
    try {
      const startedAt = now();

      if (!isEnabled()) return false;
      if (isTestTraffic({ channel, user: userId }, env)) return false;
      if (installStore.read()) return false;

      const day = utcDay(startedAt);
      if (!day) return false;

      const installId = randomBytes(16).toString('hex');
      const installKey = hashUserKey(installId, userSalt());
      const claimed = installStore.claim({
        version: 1,
        install_id: installId,
        first_run_at: new Date(startedAt).toISOString(),
        first_run_day: day
      });

      if (!claimed) return false;

      cachedInstallKey = installKey ?? hashUserKey(installId, userSalt());
      cachedInstallKeyLoaded = true;

      const accepted = capture(ANALYTICS_EVENTS.FIRST_RUN, {
        ...identify({ teamId, userId }),
        ...(installKey ? { install_key: installKey } : {}),
        day
      });

      // Nothing was queued, so let a later start try again.
      if (!accepted) installStore.clear();

      return accepted;
    } catch {
      return false;
    }
  }

  /**
   * Records the day of the first successful reply and returns it, so the reply
   * can carry `first_reply_day`. Returns undefined when this is not the first
   * reply or when no install marker exists. Call it only for counted traffic.
   */
  function markFirstReply({ at } = {}) {
    try {
      if (!isEnabled()) return undefined;

      const marker = installStore.read();
      if (!marker || marker.first_reply_day) return undefined;

      // Defaults to the send instant; the handler passes the day it started.
      const day = utcDay(at ?? now());
      if (!day) return undefined;
      if (!installStore.update({ ...marker, first_reply_day: day })) return undefined;

      return day;
    } catch {
      return undefined;
    }
  }

  return { capture, identify, isEnabled, recordFirstRun, markFirstReply };
}

/** Process-wide client configured from the environment. */
export const analytics = createAnalytics();
