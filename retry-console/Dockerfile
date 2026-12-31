# Build from the repository root. The customer bundle already contains dist/.
ARG CONSOLE_SOURCE=compiled
FROM node:22-alpine AS compiled
WORKDIR /workspace/retry-console
COPY retry-console/package.json retry-console/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY console-login.ts /workspace/
COPY retry-console/index.html retry-console/tsconfig.json retry-console/vite.config.ts ./
COPY retry-console/src ./src
RUN npm run build

FROM scratch AS packaged
COPY retry-console/dist /workspace/retry-console/dist

FROM ${CONSOLE_SOURCE} AS assets
FROM public.ecr.aws/docker/library/nginx@sha256:5616878291a2eed594aee8db4dade5878cf7edcb475e59193904b198d9b830de
COPY --from=assets /workspace/retry-console/dist/ /usr/share/nginx/html/
EXPOSE 80
