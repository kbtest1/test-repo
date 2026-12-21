# Production image for the Slack AI Assistant (Socket Mode worker).
# Node 24 is required: @slack/bolt 3.x is CommonJS, and only Node 24 exposes its
# named exports to ESM importers. Node 20 and Node 22 fail at import time.
FROM node:24.22.3-bookworm-slim

ENV NODE_ENV=production

WORKDIR /app

# Install production dependencies only, from the lockfile, before copying source
# so that the dependency layer is cached across source changes.
COPY --chown=node:node package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY --chown=node:node src ./src

# npm run verify:analytics runs node scripts/verify-analytics.mjs, so the script
# has to be in the image.
COPY --chown=node:node scripts ./scripts

# The base image already provides the non-root user "node" with uid 1000 / gid 1000.
USER node

# Liveness only. The health endpoint is off unless PORT is set and listens on
# all interfaces by default (HOST overrides); Bolt retries a Slack outage
# forever, so its 503 is not a readiness failure. When PORT is unset the check
# exits 0 without touching the network.
HEALTHCHECK --interval=30s --timeout=3s --start-period=60s --retries=3 \
  CMD node -e "if (!process.env.PORT) process.exit(0); fetch('http://127.0.0.1:' + process.env.PORT + '/health', { signal: AbortSignal.timeout(2000) }).then(() => process.exit(0)).catch(() => process.exit(1))"

CMD ["node", "src/index.js"]
