FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci

# docker-compose.ymlが使う開発用のステージ
FROM deps AS dev
COPY . .
EXPOSE 3000
CMD ["npm", "run", "dev"]

FROM deps AS builder
COPY . .
RUN npm run build

# 本番用のステージ。gcloud run deploy --sourceは最後のステージをビルドするため、末尾に置く。
FROM node:22-alpine AS runner
WORKDIR /app
ENV NODE_ENV=production
# server.jsは既定でHOSTNAMEのアドレスだけを待ち受けるため、コンテナ外から届くようにする。
ENV HOSTNAME=0.0.0.0
COPY --from=builder --chown=node:node /app/.next/standalone ./
COPY --from=builder --chown=node:node /app/.next/static ./.next/static
COPY --from=builder --chown=node:node /app/public ./public
USER node
EXPOSE 3000
CMD ["node", "server.js"]
