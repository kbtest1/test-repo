# Production image for the Slack AI Assistant (Socket Mode worker).
# Node is pinned to 24.22.3 so that builds are reproducible: it is the version
# the lockfile was generated with. @slack/bolt 5.1.0 also runs on Node 22.23.5,
# and the test suite passes on both versions.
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
