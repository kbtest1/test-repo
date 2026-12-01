# Node 24 is required. On Node 20 and 22 the app cannot start: the ESM named
# import `{ App, LogLevel } from '@slack/bolt'` does not resolve against that
# CommonJS package there, so module loading fails before any handler runs.
FROM node:24-slim

WORKDIR /app

ENV NODE_ENV=production
# Set PORT to enable the GET /health readiness route.
ENV PORT=3000

COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force

COPY src ./src

USER node

EXPOSE 3000

CMD ["node", "src/index.js"]
