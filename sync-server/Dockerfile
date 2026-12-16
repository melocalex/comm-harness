FROM node:22-alpine
WORKDIR /app
COPY package.json server.mjs ./
ENV PORT=48200
ENV HOST=0.0.0.0
ENV SYNC_DATA_DIR=/data
VOLUME ["/data"]
EXPOSE 48200
CMD ["node", "server.mjs"]
