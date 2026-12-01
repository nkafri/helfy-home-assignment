FROM node:24.22.3-slim
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY src ./src
USER node
EXPOSE 65530
CMD ["node", "src/index.js"]
