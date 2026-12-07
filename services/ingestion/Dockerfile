# syntax=docker/dockerfile:1
# Build context: services/ingestion
FROM golang:1.24-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN --mount=type=cache,target=/go/pkg/mod go mod download
COPY . .
RUN --mount=type=cache,target=/go/pkg/mod --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/ingestion .

FROM alpine:3.21 AS runtime
RUN addgroup -S -g 1001 app && adduser -S -u 1001 -G app app
COPY --from=build /out/ingestion /usr/local/bin/ingestion
USER 1001:1001
EXPOSE 8080
ENTRYPOINT ["ingestion"]