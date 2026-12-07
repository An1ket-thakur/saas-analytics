# syntax=docker/dockerfile:1
# Build context: repo root (docker compose does this).
FROM node:22-alpine AS build
RUN corepack enable
WORKDIR /repo

COPY .npmrc package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY services/api/package.json services/api/package.json
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --store-dir /pnpm/store --filter @analytics/api

COPY tsconfig.base.json ./
COPY services/api services/api
RUN pnpm --filter @analytics/api build
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm --filter @analytics/api deploy --legacy --prod --store-dir /pnpm/store /out

FROM node:22-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production
COPY --from=build --chown=node:node /out/ ./
USER node
EXPOSE 3001
CMD ["node", "dist/main.js"]