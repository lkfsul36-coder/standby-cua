FROM rust:1.82-slim AS build
WORKDIR /src
COPY . .
RUN cargo build --release
FROM debian:bookworm-slim
COPY --from=build /src/target/release/standby-cua /usr/local/bin/standby-cua
ENTRYPOINT ["standby-cua", "bridge"]
