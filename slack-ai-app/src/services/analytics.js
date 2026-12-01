// Provider-agnostic product analytics for the Slack AI assistant.
//
// Inert until ANALYTICS_API_KEY is set. Events go to any PostHog-compatible
// capture endpoint. Three rules hold here: nothing may throw into a Slack
// handler, only allow-listed properties leave the process, and a Slack user id
// never leaves raw. It is replaced by a salted hash (`user_key`), so the same
// person maps to the same value without the id being reversible.

import { createHmac } from 'node:crypto';

const DEFAULT_HOST = 'https://us.i.posthog.com';
const MAX_STRING_LENGTH = 120;
const REQUEST_TIMEOUT_MS = 2000;
const USER_KEY_LENGTH = 32;

export const ANALYTICS_EVENTS = Object.freeze({
  MESSAGE_RECEIVED: 'message_received',
  THREAD_CONTEXT_LOADED: 'thread_context_loaded',
  MODEL_COMPLETION_FINISHED: 'model_completion_finished',
  REPLY_POSTED: 'reply_posted',
  HANDLER_FAILED: 'handler_failed',
  ASK_AI_COMMAND_INVOKED: 'ask_ai_command_invoked'
});

// The team id, a salted user hash, coarse buckets, timings and outcomes are
// enough for funnels; free text and raw user ids are never on the list.
export const ALLOWED_PROPERTY_KEYS = [
  'team_id',
  'user_key',
  'request_id',
  'source',
  'channel_type',
  'outcome',
  'failed_step',
  'error_type',
  'error_class',
  'model',
  'duration_ms',
  'latency_ms',
  'slack_ok',
  'success',
  'thread_reply',
  'message_length_bucket',
  'response_length_bucket',
  'context_message_count'
];

/**
 * Coarse channel class from the id prefix, so no channel id leaves the process.
 * `G` covers private channels and multi-person DMs; the id alone cannot tell
 * them apart.
 */
export function channelTypeOf(channelId) {
  if (typeof channelId !== 'string' || channelId.length === 0) return undefined;

  if (channelId.startsWith('C')) return 'channel';
  if (channelId.startsWith('G')) return 'group';
  if (channelId.startsWith('D')) return 'dm';

  return undefined;
}

/**
 * Bounded error class for the error-rate cohort. Reads only `name`, `code` and
 * `status`: an error message can carry a token or request data.
 */
export function errorClassOf(error) {
  const name = typeof error?.name === 'string' ? error.name : '';
  const code = error?.code;
  const status = error?.status;

  if (/rate_?limit/i.test(name) || code === 429 || status === 429) return 'rate_limit';
  if (/timeout|timedout|abort/i.test(name) || code === 'ETIMEDOUT') return 'timeout';
  if (status === 401 || status === 403) return 'auth';
  if (typeof status === 'number' && status >= 500) return 'upstream_5xx';
  if (/slack/i.test(name) || /slack/i.test(String(error?.code ?? ''))) return 'slack_api';

  return 'unknown';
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
export function createAnalytics({ env = process.env, fetchImpl, now = () => Date.now() } = {}) {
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

  function identify({ teamId, userId } = {}) {
    const salt = typeof env.ANALYTICS_USER_SALT === 'string' ? env.ANALYTICS_USER_SALT.trim() : '';
    const userKey = hashUserKey(userId, salt);

    return {
      ...(teamId ? { team_id: teamId } : {}),
      ...(userKey ? { user_key: userKey } : {})
    };
  }

  /** Sends one event; returns false when analytics is off or anything failed. */
  function capture(event, properties = {}) {
    try {
      if (!Object.values(ANALYTICS_EVENTS).includes(event)) return false;

      const config = resolveConfig();
      if (!config) return false;

      const clean = sanitizeProperties(properties);
      const distinctId =
        clean.team_id && clean.user_key
          ? `${clean.team_id}:${clean.user_key}`
          : clean.team_id || 'unknown-slack-identity';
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

  return { capture, identify, isEnabled };
}

/** Process-wide client configured from the environment. */
export const analytics = createAnalytics();
