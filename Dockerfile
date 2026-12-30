FROM ghcr.io/gleam-lang/gleam:v1.19.2-erlang AS builder
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl unzip ca-certificates \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app

COPY shared/ ./shared/
COPY client/ ./client/
COPY server/ ./server/

RUN cd /app/client \
 && gleam deps download \
 && gleam run -m lustre/dev build --minify --outdir=dist \
 && mkdir -p /srv/client \
 && cp /app/client/dist/red_tetris_client.js /srv/client/red_tetris_client.js \
 && cp /app/client/static/index.html /srv/client/index.html \
 && cp /app/client/static/style.css /srv/client/style.css

RUN cd /app/server \
 && gleam deps download \
 && gleam export erlang-shipment

FROM erlang:29-slim
WORKDIR /app
COPY --from=builder /app/server/build/erlang-shipment /app
COPY --from=builder /srv/client /srv/client
ENV PORT=4433 CLIENT_DIR=/srv/client
USER nobody
EXPOSE 4433
CMD ["/app/entrypoint.sh", "run"]
