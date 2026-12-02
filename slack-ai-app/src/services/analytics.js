// Provider-agnostic product analytics for the Slack AI assistant.
//
// Inert until ANALYTICS_API_KEY is set. Events go to any PostHog-compatible
// capture endpoint. Three rules hold here: nothing may throw into a Slack
// handler, only allow-listed properties leave the process, and a Slack user id
// never leaves raw. It is replaced by a salted hash (`user_key`), so the same
// person maps to the same value without the id being reversible.

import { createHmac, randomUUID } from 'node:crypto';

const DEFAULT_HOST = 'https://us.i.posthog.com';
const MAX_STRING_LENGTH = 120;
const REQUEST_TIMEOUT_MS = 2000;
const USER_KEY_LENGTH = 32;
const UUID_V4_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const MODEL_PATTERN = /^[A-Za-z0-9._:-]{1,60}$/;
// Slack reports a rate limit as `slack_webapi_rate_limited_error` with no
// numeric status, so the code and name are matched as well.
const RATE_LIMIT_PATTERN = /rate[_-]?limit/i;

export const ANALYTICS_EVENTS = Object.freeze({
  MESSAGE_RECEIVED: 'message_received',
  THREAD_CONTEXT_LOADED: 'thread_context_loaded',
  MODEL_COMPLETION_FINISHED: 'model_completion_finished',
  REPLY_POSTED: 'reply_posted',
  HANDLER_FAILED: 'handler_failed',
  ASK_AI_COMMAND_INVOKED: 'ask_ai_command_invoked'
});

// `channel_type` is a closed set: the Slack conversation kind, never the id.
export const CHANNEL_TYPES = Object.freeze(['channel', 'group', 'dm']);

// A bounded error vocabulary. The raw message can carry tokens or user data, so
// only these values may leave the process.
export const ERROR_CLASSES = Object.freeze([
  'auth_error',
  'rate_limit',
  'timeout',
  'network_error',
  'slack_error',
  'model_error',
  'unknown_error'
]);

// The team id, a salted user hash, coarse buckets, timings and outcomes are
// enough for funnels; free text and raw user ids are never on the list.
export const ALLOWED_PROPERTY_KEYS = [
  'team_id',
  'user_key',
  'source',
  'outcome',
  'failed_step',
  'error_type',
  'error_class',
  'duration_ms',
  'latency_ms',
  'success',
  'thread_reply',
  'channel_type',
  'request_id',
  'model',
  'slack_ok',
  'message_length_bucket',
  'response_length_bucket',
  'context_message_count'
];

// Keys the analytics contract must never forward, even if a caller passes them.
const BLOCKED_PROPERTY_KEYS = Object.freeze(['user', 'channel', 'error_message', 'notification']);

/** A fresh v4 UUID for one handler attempt; it holds no Slack identifiers. */
export function newRequestId() {
  return randomUUID();
}

/**
 * Maps a Slack conversation to `channel`, `group` or `dm`. Slack reports
 * `channel_type` as `channel`, `group`, `mpim`, `im` or `app_home`; without it,
 * the id prefix decides. Anything unrecognised yields undefined, so the field
 * is omitted rather than guessed.
 */
export function channelTypeOf({ channelType, channelId } = {}) {
  const type = typeof channelType === 'string' ? channelType.toLowerCase() : '';

  if (type === 'channel') return 'channel';
  if (type === 'group' || type === 'mpim') return 'group';
  if (type === 'im' || type === 'app_home') return 'dm';

  const id = typeof channelId === 'string' ? channelId : '';

  if (id.startsWith('C')) return 'channel';
  if (id.startsWith('G')) return 'group';
  if (id.startsWith('D')) return 'dm';

  return undefined;
}

/** Collapses any thrown value into the bounded error vocabulary. */
export function classifyErrorClass(error = {}, { step } = {}) {
  const status = Number(error?.status ?? error?.statusCode ?? 0);
  const name = String(error?.name ?? '');
  const code = String(error?.code ?? '').toUpperCase();

  if (status === 401 || status === 403) return 'auth_error';
  if (status === 429) return 'rate_limit';
  if (RATE_LIMIT_PATTERN.test(code) || RATE_LIMIT_PATTERN.test(name)) return 'rate_limit';
  if (error?.data?.error === 'ratelimited') return 'rate_limit';
  if (name === 'TimeoutError' || name === 'AbortError' || code === 'ETIMEDOUT') return 'timeout';
  if (['ECONNRESET', 'ENOTFOUND', 'EAI_AGAIN', 'ECONNREFUSED', 'EPIPE'].includes(code)) {
    return 'network_error';
  }
  if (step === ANALYTICS_EVENTS.REPLY_POSTED) return 'slack_error';
  if (step === ANALYTICS_EVENTS.MODEL_COMPLETION_FINISHED) return 'model_error';
  if (status >= 500) return 'model_error';

  return 'unknown_error';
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

/**
 * Returns the accepted form of one allow-listed value, or undefined when the
 * value must not leave the process. Closed-set and shape checks live here so a
 * caller cannot widen what the allow-list allows.
 */
function acceptedValue(key, value) {
  if (key === 'request_id') {
    return typeof value === 'string' && UUID_V4_PATTERN.test(value) ? value : undefined;
  }

  if (key === 'channel_type') {
    return CHANNEL_TYPES.includes(value) ? value : undefined;
  }

  if (key === 'error_class') {
    return ERROR_CLASSES.includes(value) ? value : undefined;
  }

  if (key === 'model') {
    return typeof value === 'string' && MODEL_PATTERN.test(value) ? value : undefined;
  }

  if (key === 'latency_ms') {
    return typeof value === 'number' && Number.isFinite(value) && value >= 0 ? value : undefined;
  }

  if (key === 'slack_ok') {
    return typeof value === 'boolean' ? value : undefined;
  }

  if (typeof value === 'boolean' || (typeof value === 'number' && Number.isFinite(value))) {
    return value;
  }

  if (typeof value === 'string' && value.length > 0 && value.length <= MAX_STRING_LENGTH) {
    return value;
  }

  return undefined;
}

/** Drops blocked keys, unknown keys, out-of-set values and over-long strings. */
export function sanitizeProperties(properties = {}) {
  const clean = {};

  for (const key of ALLOWED_PROPERTY_KEYS) {
    if (BLOCKED_PROPERTY_KEYS.includes(key)) continue;

    const value = acceptedValue(key, properties[key]);

    if (value !== undefined) clean[key] = value;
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
