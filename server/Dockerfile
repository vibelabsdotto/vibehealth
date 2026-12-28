FROM oven/bun:1.3-alpine
WORKDIR /app
RUN apk add --no-cache curl && mkdir /data && chown bun:bun /data
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production
COPY src ./src
ENV NODE_ENV=production DATA_DIR=/data PORT=3000
USER bun
VOLUME /data
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s CMD curl -fsS http://localhost:3000/health || exit 1
CMD ["bun", "src/index.ts"]
