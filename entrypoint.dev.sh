#!/bin/bash
set -e

# Remove a potentially pre-existing server.pid for Rails
rm -f /app/tmp/pids/server.pid

cd /app

# Run a command unless its output exists and its input files are unchanged since
# it last succeeded, according to the stamp file.
unless_current() {
  local stamp=$1 output=$2 inputs=$3 current
  shift 3
  # shellcheck disable=SC2086 # inputs is a list of paths
  current="$(find $inputs \( -path app/javascript/api -o -name .svelte-check \) -prune -o -type f -print0 |
    sort -z | xargs -0 sha256sum | sha256sum)"
  if [ -e "$output" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$current" ]; then
    return
  fi
  rm -f "$stamp"
  "$@" || return
  mkdir -p "$(dirname "$stamp")"
  echo "$current" > "$stamp"
}

js_packages="package.json bun.lock bunfig.toml patches"
routes="config/routes.rb config/initializers/js_from_routes.rb Gemfile.lock"

# The gem and node_modules volumes outlive the image that first filled them, so
# install whatever the current lockfiles add. The stamps live in the volumes, and
# .agents/setup checks that they exist.
if [ -f Gemfile ]; then
  unless_current /usr/local/bundle/.installed /usr/local/bundle/gems "Gemfile Gemfile.lock" \
    bundle install ||
    echo "Warning: bundle install failed; the installed gems do not match Gemfile.lock"
fi
if [ -f package.json ]; then
  unless_current node_modules/.installed node_modules/.bun "$js_packages" \
    bun install --frozen-lockfile ||
    echo "Warning: bun install failed; node_modules does not match bun.lock"
fi

# The docs do not depend on Rails or Vite output, so build them alongside.
if [ -f package.json ]; then
  { unless_current tmp/build-stamps/docs public/docs.md \
    "docs public/images blume.config.ts theme.css config/themes.yml $js_packages" \
    bun run build:docs ||
    echo "Warning: Blume docs build failed; the Rails docs fallback will be used"; } &
fi

# Generate js_from_routes TypeScript path helpers. These files are gitignored
# (see .gitignore) so they need to exist before Vite/svelte-check run. The
# Rails reloader regenerates on route changes during the dev session, but on
# a fresh container start app/javascript/api/ would otherwise be empty.
if [ -f Gemfile ]; then
  unless_current tmp/build-stamps/routes app/javascript/api/index.ts "$routes" \
    bundle exec rake js_from_routes:generate ||
    echo "Warning: js_from_routes generation failed; Rails reloader will retry on first request"
fi

# Build Vite SSR bundle now that source code is mounted
if [ -f package.json ]; then
  unless_current tmp/build-stamps/ssr public/vite-ssr/ssr.js \
    "app/javascript app/assets/tailwind config/vite.json vite.config.ts svelte.config.js tsconfig.json $routes $js_packages" \
    bin/vite build --ssr 2>/dev/null ||
    echo "Warning: Vite SSR build failed; will retry on next container start"
fi

wait

# Then exec the container's main process (what's set as CMD in the Dockerfile)
exec "$@"
