# syntax=docker/dockerfile:1
# Build context: repo root (docker compose does this). One-off image that runs the SQL migrations.
FROM node:22-alpine
RUN corepack enable
WORKDIR /repo

# Dependencies first so this layer is cached until package files change.
COPY .npmrc package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY migrations/package.json migrations/package.json
# The cache mount keeps downloaded packages between attempts, so a dropped connection
# resumes instead of starting over.
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --store-dir /pnpm/store --filter @analytics/migrations

COPY migrations/sql migrations/sql

WORKDIR /repo/migrations
USER node
# DATABASE_URL (as app_owner) is provided by Compose / CI / the deploy.
CMD ["pnpm", "run", "migrate", "up"]