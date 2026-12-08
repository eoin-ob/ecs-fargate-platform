# Build natively on the build machine, cross-compile for the target (fast on Apple silicon too).
#checkov:skip=CKV_DOCKER_2:ECS ignores Dockerfile HEALTHCHECK and uses the ALB /health check; distroless has no shell to run one
FROM --platform=$BUILDPLATFORM golang:1.24-alpine AS build
ARG TARGETOS=linux
ARG TARGETARCH=amd64
ARG VERSION=dev
ARG BROKEN=false
WORKDIR /src
COPY go.mod ./
COPY *.go ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${VERSION} -X main.broken=${BROKEN}" -o /out/app .

# Minimal, non-root runtime image (no shell, no package manager).
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/app /app
USER nonroot:nonroot
EXPOSE 8080
ENTRYPOINT ["/app"]
