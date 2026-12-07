# syntax=docker/dockerfile:1
# Build context: repo root (docker compose does this).
FROM node:22-alpine AS build
RUN corepack enable
WORKDIR /repo

# Dependencies first so this layer is cached until package files change.
# The cache mount keeps downloaded packages between attempts (a dropped connection resumes).
COPY .npmrc package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY services/worker/package.json services/worker/package.json
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --store-dir /pnpm/store --filter @analytics/worker

COPY tsconfig.base.json ./
COPY services/worker services/worker
RUN pnpm --filter @analytics/worker build
# Production-only copy of the package (dist + prod node_modules) with no workspace plumbing.
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm --filter @analytics/worker deploy --legacy --prod --store-dir /pnpm/store /out

FROM node:22-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build --chown=node:node /out/ ./
USER node
CMD ["node", "dist/index.js"]