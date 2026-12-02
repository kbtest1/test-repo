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

# The base image already provides the non-root user "node" with uid 1000 / gid 1000.
USER node

# The health endpoint listens on PORT and is disabled when PORT is unset.
EXPOSE 3000

CMD ["node", "src/index.js"]
