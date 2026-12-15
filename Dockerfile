# See https://hexdocs.pm/phoenix/Mix.Tasks.Phx.Gen.Release.html for more information about this dockerfile.
# It was generated using mix phx.gen.release
#
# The build, development and release images are based on Alpine Linux. The release image only
# contains the libraries the Erlang release links against, which keeps the number of packages
# that need security updates small.
#
# This file is based on these images:
#
#   - https://hub.docker.com/r/hexpm/elixir/tags?name=alpine - for the build image
#   - https://hub.docker.com/_/alpine/tags - for the release image
#   - https://pkgs.alpinelinux.org/packages - resource for finding needed packages
#
ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=29.2
ARG ALPINE_VERSION=3.25.0

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-alpine-${ALPINE_VERSION}"
ARG RUNNER_IMAGE="alpine:${ALPINE_VERSION}"

# This is our base image for development as well as building the production image:
FROM ${BUILDER_IMAGE} AS base

# Install node and the build dependencies. NODE_MAJOR pins the Node version
# (keep in sync with the "engines" expectations of the frontend packages).
ENV NODE_MAJOR=26

RUN apk add --no-cache \
  ca-certificates \
  curl \
  "nodejs~=$NODE_MAJOR" \
  npm \
  build-base \
  inotify-tools \
  postgresql-client \
  git \
  cmake

# Install pnpm via Corepack (keep in sync with packageManager in assets/package.json).
# Corepack is no longer bundled with Node 25+, so install it first.
ENV PNPM_VERSION=12.25.1
RUN npm install -g corepack && corepack enable && corepack prepare pnpm@$PNPM_VERSION --activate

# Alpine has no glibc locales; C.UTF-8 gives the BEAM a UTF-8 environment
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force && \
  mix local.rebar --force

# This is the image we use during development:
FROM base AS development

# Install mix dependencies
COPY mix.exs mix.lock ./
RUN mix do deps.get

# Install node packages (fails if the lockfile and manifest differ):
COPY assets/package.json assets/pnpm-lock.yaml assets/pnpm-workspace.yaml ./assets/
RUN pnpm --dir assets install --frozen-lockfile

# This is the image we use to build the production image:
FROM base AS production_builder

# set build ENV
ENV MIX_ENV="prod"
ENV NODE_ENV="production"
ENV ERL_FLAGS="+JPperf true"

# install mix dependencies
COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY config/config.exs config/${MIX_ENV}.exs config/
RUN mix deps.compile

COPY priv priv

COPY lib lib

# Install node packages (fails if the lockfile and manifest differ):
COPY assets/package.json assets/pnpm-lock.yaml assets/pnpm-workspace.yaml ./assets/
RUN pnpm --dir assets install --frozen-lockfile

COPY assets assets

# compile assets
RUN mix assets.deploy

# Compile the release
RUN mix compile

# Changes to config/runtime.exs don't require recompiling the code
COPY config/runtime.exs config/

COPY rel rel
RUN mix release

# start a new build stage so that the final image will only contain
# the compiled release and other runtime necessities
FROM ${RUNNER_IMAGE} AS production

# postgresql-client provides pg_isready, which bin/server uses to wait for the database
RUN apk add --no-cache ca-certificates postgresql-client libstdc++ libgcc ncurses-libs openssl

ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

WORKDIR "/app"
# create a dedicated non-root user with a fixed numeric id
RUN addgroup -g 10001 -S qrstorage && adduser -u 10001 -S -G qrstorage -H -s /sbin/nologin qrstorage
RUN chown 10001:10001 /app

# set runner ENV
ENV MIX_ENV="prod"

# Only copy the final release from the build stage
COPY --from=production_builder --chown=10001:10001 /app/_build/${MIX_ENV}/rel/qrstorage ./

USER 10001

CMD ["/app/bin/server"]