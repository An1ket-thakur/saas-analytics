# syntax=docker/dockerfile:1
# Build context: repo root (docker compose does this).
FROM node:22-alpine AS build
RUN corepack enable
WORKDIR /repo
ENV NEXT_TELEMETRY_DISABLED=1

COPY .npmrc package.json pnpm-workspace.yaml pnpm-lock.yaml ./
COPY services/dashboard/package.json services/dashboard/package.json
RUN --mount=type=cache,id=pnpm,target=/pnpm/store \
    pnpm install --frozen-lockfile --store-dir /pnpm/store --filter @analytics/dashboard

COPY services/dashboard services/dashboard
RUN pnpm --filter @analytics/dashboard build

FROM node:22-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    HOSTNAME=0.0.0.0 \
    PORT=3000
# The standalone output mirrors the repo layout (outputFileTracingRoot is the repo root).
COPY --from=build --chown=node:node /repo/services/dashboard/.next/standalone ./
COPY --from=build --chown=node:node /repo/services/dashboard/.next/static ./services/dashboard/.next/static
USER node
EXPOSE 3000
CMD ["node", "services/dashboard/server.js"]