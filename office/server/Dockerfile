# Build from the office/ folder (the server bundles shared files from packages/):
#   docker build -f server/Dockerfile -t office-server .
# Run:
#   docker run -p 8787:8787 -v office-data:/data office-server

FROM node:22-alpine AS build
WORKDIR /src
COPY packages/crypto/src packages/crypto/src
COPY packages/sync/src/protocol.ts packages/sync/src/protocol.ts
COPY server/package.json server/package-lock.json server/
RUN cd server && npm ci --omit=dev --no-audit --no-fund && npm i --no-save --no-audit --no-fund esbuild@0.28.2
COPY server/tsconfig.json server/build.mjs server/
COPY server/src server/src
RUN cd server && node build.mjs

FROM node:22-alpine
ENV NODE_ENV=production PORT=8787 HOST=0.0.0.0 DATA_DIR=/data
WORKDIR /app
COPY --from=build /src/server/dist/server.mjs /app/server.mjs
RUN mkdir -p /data && chown node:node /data
USER node
VOLUME /data
EXPOSE 8787
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||8787)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "--disable-warning=ExperimentalWarning", "/app/server.mjs"]
